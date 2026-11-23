#!/usr/bin/env bash
# ci-record.sh JOB LOG OUT: turn one CI job's output into a JSON record.
#
# The numbers come from what the suites printed in LOG, never from the README,
# so a record cannot claim more than the run showed. Unknown fields are null.
# Plain bash and sed so it runs in the FreeBSD VM too (no jq needed here).
#
# "summary" is a display string built from those same parsed numbers, for the
# README badges: a bare "22" reads as a count without its denominator, and
# shields.io cannot combine two JSON fields into one label. It asserts nothing
# the metrics do not already say, and is null when a number is missing.
set -u
job=$1 log=$2 out=$3

num() { sed -n "$1" "$log" | tail -1; }       # first capture of a sed -n s///p
cnt() { grep -c -E "$1" "$log" || true; }
js()  { if [ -n "${1-}" ]; then printf '%s' "$1"; else printf null; fi; }
str() { if [ -n "${1-}" ]; then printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"; else printf null; fi; }
# "a/b" only when both parts are present; empty otherwise, so str() makes it null
ratio() { if [ -n "${1-}" ] && [ -n "${2-}" ]; then printf '%s/%s' "$1" "$2"; fi; }
# integer sum of the arguments that are non-empty integers; empty if none are
sum() { local t='' n; for n in "$@"; do case $n in ''|*[!0-9]*) continue;; esac; t=$(( ${t:-0} + n )); done; printf '%s' "${t-}"; }

# Same search as the Makefile: FreeBSD's package installs guile3, not guile.
guile_bin=${GUILE:-$(command -v guile3 || command -v guile-3.0 || command -v guile || echo guile)}
guile_v=$("$guile_bin" --version 2>/dev/null | head -1)
gforth_v=$(${GFORTH:-gforth} --version 2>&1 | head -1)

summary=
case "$job" in
  test|freebsd|macos)
    unit_pass=$(cnt '^PASS (cell|vm|outer)-test')
    unit_fail=$(cnt '^FAIL (cell|vm|outer)-test')
    diff_lines=$(num 's/^PASS frames-diff (\([0-9]*\) lines.*/\1/p')
    if grep -q '^PASS frames-diff' "$log"; then diff_pass=true; else diff_pass=false; fi
    unit_total=$(sum "$unit_pass" "$unit_fail")
    if [ "$job" = macos ]; then
      layer0_pass=$(num 's/^layer 0: \([0-9]*\)\/[0-9]*/\1/p')
      layer0_total=$(num 's/^layer 0: [0-9]*\/\([0-9]*\)/\1/p')
      metrics=$(printf '{"unit_pass":%s,"unit_fail":%s,"diff_lines":%s,"diff_pass":%s,"layer0_pass":%s,"layer0_total":%s}' \
        "$(js "$unit_pass")" "$(js "$unit_fail")" "$(js "$diff_lines")" "$diff_pass" \
        "$(js "$layer0_pass")" "$(js "$layer0_total")")
      summary=$(ratio "$unit_pass" "$unit_total")
      [ -n "$summary" ] && [ -n "$(ratio "$layer0_pass" "$layer0_total")" ] &&
        summary="$summary suites, $(ratio "$layer0_pass" "$layer0_total") trials"
    else
      metrics=$(printf '{"unit_pass":%s,"unit_fail":%s,"diff_lines":%s,"diff_pass":%s}' \
        "$(js "$unit_pass")" "$(js "$unit_fail")" "$(js "$diff_lines")" "$diff_pass")
      summary=$(ratio "$unit_pass" "$unit_total")
    fi ;;
  trials)
    layer0_pass=$(num 's/^layer 0: \([0-9]*\)\/[0-9]*/\1/p')
    layer0_total=$(num 's/^layer 0: [0-9]*\/\([0-9]*\)/\1/p')
    metrics=$(printf '{"layer0_pass":%s,"layer0_total":%s,"pass":%s,"fail":%s,"skip":%s}' \
      "$(js "$layer0_pass")" "$(js "$layer0_total")" \
      "$(js "$(num 's/^pass \([0-9]*\) .*/\1/p')")" \
      "$(js "$(num 's/^pass [0-9]*  fail \([0-9]*\).*/\1/p')")" \
      "$(js "$(num 's/.*skip \([0-9]*\)$/\1/p')")")
    summary=$(ratio "$layer0_pass" "$layer0_total") ;;
  mutants)
    killed=$(num 's/^mutants killed \([0-9]*\).*/\1/p')
    survived=$(num 's/.*survived \([0-9]*\).*/\1/p')
    not_applied=$(num 's/.*not applied \([0-9]*\).*/\1/p')
    metrics=$(printf '{"killed":%s,"survived":%s,"not_applied":%s,"by_oracle":{"compile":%s,"unit":%s,"diff":%s}}' \
      "$(js "$killed")" "$(js "$survived")" "$(js "$not_applied")" \
      "$(cnt '^killed \(compile')" "$(cnt '^killed \(unit')" "$(cnt '^killed \(diff')")
    summary=$(ratio "$killed" "$(sum "$killed" "$survived" "$not_applied")") ;;
  *) metrics='{}' ;;
esac

mkdir -p "$(dirname "$out")"
printf '{"job":%s,"status":%s,"summary":%s,"sha":%s,"ref":%s,"run_id":%s,"run_attempt":%s,"event":%s,"date":%s,"os":%s,"guile":%s,"gforth":%s,"metrics":%s}\n' \
  "$(str "$job")" "$(str "${JOB_STATUS:-unknown}")" "$(str "$summary")" \
  "$(str "${GITHUB_SHA:-$(git rev-parse HEAD 2>/dev/null)}")" \
  "$(str "${GITHUB_REF_NAME:-}")" "$(js "${GITHUB_RUN_ID:-}")" "$(js "${GITHUB_RUN_ATTEMPT:-}")" \
  "$(str "${GITHUB_EVENT_NAME:-local}")" "$(str "$(date -u +%Y-%m-%dT%H:%M:%SZ)")" \
  "$(str "$(uname -sm)")" "$(str "$guile_v")" "$(str "$gforth_v")" "$metrics" > "$out"
cat "$out"
