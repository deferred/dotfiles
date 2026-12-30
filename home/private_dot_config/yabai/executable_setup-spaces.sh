#!/usr/bin/env bash

# shellcheck source=SCRIPTDIR/lib/bootstrap.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/bootstrap.sh"

# The first five labels live on the lower display index, the rest on the next.
SPACES_ON_FIRST_DISPLAY=5

# Add Mission Control spaces with `yabai -m space --create` until every
# label has a space. yabai can exit 0 without adding one, so query again
# after each call and stop if the space count did not rise.
create_missing_spaces() {
	read_spaces || return 1

	local count total before
	count="$(space_count)"
	total="${#YABAI_SPACE_LABELS[@]}"
	while [ "$count" -lt "$total" ]; do
		log_info "creating space $((count + 1)) of $total"
		before="$count"
		yabai_soft -m space --create
		read_spaces || return 1
		count="$(space_count)"
		if [ "$count" -le "$before" ]; then
			log_error "space --create did not add a space ($count/$total); check the yabai scripting addition"
			return 1
		fi
	done
}

label_spaces() {
	read_spaces || return 1

	local label index
	for label in "${YABAI_SPACE_LABELS[@]}"; do
		[ -z "$(index_of "$label")" ] || continue

		index="$(first_free_space)"
		if [ -z "$index" ]; then
			log_error "no unmanaged space available for missing label $label"
			return 1
		fi

		log_info "labeling space $index as $label"
		yabai_soft -m space "$index" --label "$label"
		read_spaces || return 1
	done
}

# The lower display index first, then the next one. A single display takes both
# halves of the label list.
read_display_pair() {
	local indexes
	indexes="$(yabai_json -m query --displays | jq -r 'map(.index) | sort | .[]')" || return 1
	if [ -z "$indexes" ]; then
		log_error "no displays found"
		return 1
	fi

	FIRST_DISPLAY="$(head -1 <<<"$indexes")"
	SECOND_DISPLAY="$(sed -n '2p' <<<"$indexes")"
	SECOND_DISPLAY="${SECOND_DISPLAY:-$FIRST_DISPLAY}"
}

distribute_spaces() {
	read_display_pair || return 1
	read_spaces || return 1

	log_info "spreading the first $SPACES_ON_FIRST_DISPLAY labels over display $FIRST_DISPLAY, the rest over display $SECOND_DISPLAY"

	local i label target current
	for i in "${!YABAI_SPACE_LABELS[@]}"; do
		label="${YABAI_SPACE_LABELS[$i]}"
		target="$FIRST_DISPLAY"
		[ "$i" -lt "$SPACES_ON_FIRST_DISPLAY" ] || target="$SECOND_DISPLAY"

		current="$(display_of_label "$label")"
		if [ -z "$current" ]; then
			log_warn "space '$label' not found, skipping"
			continue
		fi
		[ "$current" != "$target" ] || continue

		log_info "moving space '$label' from display $current to $target"
		yabai_soft -m space "$label" --display "$target"
	done
}

reorder_spaces() {
	read_spaces || return 1

	local i label target current position
	for i in "${!YABAI_SPACE_LABELS[@]}"; do
		position=$((i + 1))
		label="${YABAI_SPACE_LABELS[$i]}"

		current="$(index_of "$label")"
		if [ -z "$current" ]; then
			log_warn "space '$label' not found, skipping"
			continue
		fi
		target="$(index_at_position "$position")"
		if [ -z "$target" ]; then
			log_warn "skipping '$label': position $position does not exist"
			continue
		fi
		[ "$current" != "$target" ] || continue
		crosses_displays "$label" "$current" "$target" && continue

		log_info "moving space '$label' from index $current to $target"
		yabai_soft -m space "$label" --move "$target"
		# a move renumbers every space after it
		read_spaces || return 1
	done
}

# yabai refuses to move a space across displays, and that failure used to abort
# the whole reconciliation before any window rule was re-applied.
crosses_displays() {
	local label="$1" from to
	from="$(display_of_index "$2")"
	to="$(display_of_index "$3")"
	if [ -z "$to" ]; then
		log_warn "skipping '$label': index $3 does not exist"
		return 0
	fi
	if [ "$from" = "$to" ]; then
		return 1
	fi

	log_warn "skipping '$label': index $3 is on display $to, space is on display $from"
}

destroy_excess_spaces() {
	read_spaces || return 1

	local keepers index
	keepers="$(keeper_indexes)"
	while IFS=$'\t' read -r index _; do
		[ -n "$index" ] || continue
		is_keeper "$keepers" "$index" && continue

		log_info "destroying unmanaged space $index"
		yabai_soft -m space --destroy "$index"
	done <<<"$(reverse_table)"
}

# Purely cosmetic, so it must never fail the run. A failure here used to make
# reconcile-spaces.sh report a bogus "setup-spaces.sh failed".
log_layout() {
	local index display label
	read_spaces || TABLE=""

	log_info "final layout:"
	while IFS=$'\t' read -r index display label; do
		[ -n "$index" ] || continue
		log_info "  index $index: $label on display $display"
	done <<<"$TABLE"
}

run_pass() {
	create_missing_spaces || return 1
	label_spaces || return 1
	distribute_spaces || return 1
	reorder_spaces || return 1
	destroy_excess_spaces
}

# a successful command can be a no-op, so compare actual layouts between passes
layout_matches() {
	local i label target expected
	[ "$(space_count)" -eq "${#YABAI_SPACE_LABELS[@]}" ] || return 1
	for i in "${!YABAI_SPACE_LABELS[@]}"; do
		label="${YABAI_SPACE_LABELS[$i]}"
		target="$FIRST_DISPLAY"
		[ "$i" -lt "$SPACES_ON_FIRST_DISPLAY" ] || target="$SECOND_DISPLAY"
		expected="$(index_at_position "$((i + 1))")"
		[ -n "$expected" ] || return 1
		[ "$(index_of "$label")" = "$expected" ] || return 1
		[ "$(display_of_label "$label")" = "$target" ] || return 1
	done
}

setup_spaces() {
	local pass before passes="${SETUP_PASSES:-3}"
	read_spaces || return 1
	for ((pass = 1; pass <= passes; pass++)); do
		before="$TABLE"
		run_pass || break
		read_spaces || break
		if layout_matches; then
			log_layout
			return 0
		fi
		[ "$TABLE" != "$before" ] || break
	done

	log_layout
	log_error "space layout does not match the configured order or displays"
	return 1
}

# let the spec suite source this file without running it
${__SOURCED__:+return}

log_info "running setup-spaces"
setup_spaces
log_info "done"
