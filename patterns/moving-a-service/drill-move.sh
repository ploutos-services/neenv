#!/usr/bin/env bash
# drill-move.sh: a service moved from one machine to another by one command keeps its order, asks for health only
# once there is a door to answer, touches the old copy only after the consumer's check has passed, stops whole when
# an act fails, resumes at the act that failed and nowhere else, restores data twice only when told to, never calls
# a still-listening old copy stopped, and is not called clean when a person finished it.
#
#   ./drill-move.sh check <events>    # replay a move's act log: exit 0 when no rule was broken
#   ./drill-move.sh selftest          # the check on two example logs that must pass, and eight broken copies
#   ARM=<noorder|nodoor|nochecked|nostopped|noresume|nostate|nosilent|nohand> ./drill-move.sh selftest
#
# events: one per line, in the order they happened (# starts a comment):
#   act <n> <kind>            act <n> starts. kinds, in the order a move runs them:
#                               place     the catalogue, the inventory and the name now say the new machine
#                               state     the service's data restored on the new machine
#                               door      the certificate and the front door on the new machine
#                               deploy    the service installed and started there
#                               check     the consumer's own check, against the service's name
#                               stop-old  the old copy stopped and disabled
#                               tidy      what the old machine no longer needs, removed
#   ok <n>                    act <n> ended well
#   fail <n>                  act <n> failed: the move stops here
#   resume <n> [state-again]  the same command, told to carry on from act <n>
#   oldunit <present|absent> <listening|silent>
#                             read on the old machine by a stop-old act: is the unit there, does its port answer
#   hand <what>               a person did a step the command did not
#   moved                     the command said the move is whole
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noorder|nodoor|nochecked|nostopped|noresume|nostate|nosilent|nohand) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# check <events>: prints one REFUSED line per broken rule and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-8s line %d: %s\n", guard, NR, msg; n++; return 1 } return 0 }
    function malformed() { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    BEGIN { rank["place"] = 1; rank["state"] = 2; rank["door"] = 3; rank["deploy"] = 3; rank["check"] = 4
            rank["stop-old"] = 5; rank["tidy"] = 6   # a door may be rendered again after the deploy
            high = 0; failed = 0; again = 0; resumed = 0; n = 0; hands = 0; unit = ""; port = "" }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "act" && NF == 3 {
      i = $2 + 0; k = $3
      if (!(k in rank)) { malformed(); next }
      if (failed && !(resumed && i == failed))
        refuse("stopped", "act " i " ran after the move stopped at act " failed)
      else if (done[i] && !(k == "state" && again))
        refuse("resume", "act " i " had ended well and ran again")
      else if (was_failed[i] && kind[i] == "state" && !again)
        refuse("state", "act " i " restores data, failed part way, and ran again without being told to")
      if (rank[k] < high) refuse("order", "a " k " act after a " highname " act")
      if (k == "check" && !seen["door"] && !seen["deploy"])
        refuse("door", "the consumer was asked before any door or deploy on the new machine")
      if ((k == "stop-old" || k == "tidy") && !passed["check"])
        refuse("checked", "the old copy touched (" k ") before the consumer check passed")
      if (rank[k] > high) { high = rank[k]; highname = k }
      kind[i] = k; cur = i; unit = ""; port = ""; failed = 0; resumed = 0; next }
    $1 == "oldunit" && NF == 3 { unit = $2; port = $3; next }
    $1 == "ok" && NF == 2 {
      i = $2 + 0; if (!(i in kind)) { malformed(); next }
      if (kind[i] == "stop-old" && unit == "absent" && port == "listening")
        refuse("silent", "act " i " called the old copy stopped: no such unit, yet its port still answers")
      done[i] = 1; seen[kind[i]] = 1; passed[kind[i]] = 1; again = 0; next }
    $1 == "fail" && NF == 2 {
      i = $2 + 0; if (!(i in kind)) { malformed(); next }
      failed = i; was_failed[i] = 1; resumed = 0; next }
    $1 == "resume" && (NF == 2 || (NF == 3 && $3 == "state-again")) {
      i = $2 + 0
      if (!failed) { refuse("resume", "a resume with no stopped move"); next }
      if (i != failed) refuse("resume", "resumed at act " i ", but the move stopped at act " failed)
      again = (NF == 3); resumed = 1; next }
    $1 == "hand" && NF >= 2 { hands++; refuse("hand", "a person did a step the command did not: " substr($0, 6)); next }
    $1 == "moved" && NF == 1 {
      if (failed) refuse("stopped", "called whole while stopped at act " failed)
      next }
    { malformed() }
    END { if (bad) exit 2; exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-move.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  cat >"$d/events" <<'EOF'
# a move that ran whole: a secrets service, eleven acts in the real run, shortened to one of each kind
act 1 place
ok 1
act 2 state
ok 2
act 3 door
ok 3
act 4 deploy
ok 4
act 5 check
ok 5
act 6 stop-old
oldunit present silent
ok 6
act 7 stop-old
oldunit absent silent
ok 7
act 8 tidy
ok 8
moved
EOF
  cat >"$d/resumed" <<'EOF'
# a move that stopped once and was carried on by the same command: nothing done by hand
act 1 place
ok 1
act 2 state
fail 2
resume 2 state-again
act 2 state
ok 2
act 3 door
ok 3
act 4 deploy
ok 4
act 5 check
ok 5
act 6 stop-old
oldunit present silent
ok 6
moved
EOF
  local fails=0 wrong=()
  # run_case <name> <guard it proves> <log> <sed on the log>: an as-ran case must pass; each broken case must be
  # refused by its own guard and by no other. Under ARM, the case whose guard was removed must come out wrong.
  run_case() {
    local name=$1 guard=$2 src=$d/$3 e out rc want got
    e="$d/$name.events"
    sed -E "$4" "$src" >"$e"
    if [[ $guard != - ]] && cmp -s "$e" "$src"; then echo "case $name changed nothing" >&2; exit 2; fi
    out=$(check "$e"); rc=$?
    (( rc == 2 )) && { echo "case $name could not run" >&2; exit 2; }
    if [[ $guard == - ]]; then
      want=pass; [[ $rc == 0 && -z $out ]] && got=pass || got=fail
    else
      want=refused
      grep -q "^REFUSED $guard " <<<"$out" && ! grep '^REFUSED' <<<"$out" | grep -qv "^REFUSED $guard " && got=refused || got=missed
    fi
    if [[ $got == "$want" ]]; then printf 'ok    %-16s %s\n' "$name" "$got, as it must"
    else printf 'WRONG %-16s %s, not %s\n' "$name" "$got" "$want"; fails=$((fails + 1)); wrong+=("$guard"); fi
  }
  run_case ran-whole        -       events  ''
  run_case ran-resumed      -       resumed ''
  run_case out-of-order     order   events  's/^act 2 state$/act 2 door/; s/^act 3 door$/act 3 state/'
  run_case asked-too-early  door    events  '/^act 3 door$/,/^ok 4$/d'
  run_case old-copy-early   checked events  's/^act 5 check$/act 5 deploy/'
  run_case ran-past-a-stop  stopped resumed '/^resume 2 state-again$/d; s/^act 2 state$/act 9 door/; 0,/^act 9 door$/s//act 2 state/'
  run_case wrong-resume     resume  resumed 's/^resume 2 state-again$/resume 1 state-again/'
  run_case data-twice       state   resumed 's/^resume 2 state-again$/resume 2/'
  run_case still-listening  silent  events  's/^oldunit absent silent$/oldunit absent listening/'
  run_case by-hand          hand    resumed 's/^resume 2 state-again$/hand the restore was run from a shell\nresume 2 state-again/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: NOT proved: ${fails} case(s) wrong (${wrong[*]:-none})"; exit 1
}

case ${1:-} in
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <events>" >&2; exit 2; }; check "$2" ;;
  selftest) selftest ;;
  *)        echo "usage: $0 check <events> | selftest" >&2; exit 2 ;;
esac
