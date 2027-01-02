# Shared by scripts/mac-tests.sh, scripts/core-tests.sh and scripts/test.sh (sourced, never run by itself): how a suite's tests are
# shared out to processes that run side by side, and the proof that every one of them ran exactly once.
#
# A test is a line "Class<tab>test"; what a log says of it adds "<tab>passed|failed|skipped<tab>seconds". Everything is compared by name:
# a count that is right can hide a test left out behind one that ran twice.
#
# A log holds what the app wrote, and that need not be text: whatever reads one does it byte by byte (LC_ALL=C), and sorted lists that are
# compared are sorted so too.

TAB=$'\t'
sort() { LC_ALL=C command sort "$@"; }
comm() { LC_ALL=C command comm "$@"; }

# `fitting <processes for 12 processors> <GB each>`: how many this Mac takes. HITLIST_TEST_PARTS says it over that.
fitting() {
  local cores gb n
  if [[ -n "${HITLIST_TEST_PARTS:-}" ]]; then
    [[ "$HITLIST_TEST_PARTS" == <1-99> ]] || { print -u2 "HITLIST_TEST_PARTS must be a number from 1 to 99, not: $HITLIST_TEST_PARTS"; return 2; }
    print -- "$HITLIST_TEST_PARTS"; return
  fi
  cores=$(sysctl -n hw.ncpu); gb=$(( $(sysctl -n hw.memsize) / 1073741824 ))
  n=$(( cores * $1 / 12 )); (( n > gb / $2 )) && n=$(( gb / $2 )); (( n < 1 )) && n=1
  print -- "$n"
}

# `run_folder <folder>`: a folder of this run's own in it, and those of runs that have ended go away.
run_folder() {
  local old
  for old in "$1"/run-<->(N/); do kill -0 "${old##*-}" 2>/dev/null || rm -rf "$old"; done
  rm -rf "$1/run-$$"; mkdir -p "$1/run-$$" && print -- "$1/run-$$"
}

# Every process this script has started, and theirs: for Ctrl-C, which processes in the background do not hear.
stop_all() {
  local -a all more; more=($$)
  while (( ${#more} )); do
    more=($(ps -axo pid=,ppid= | awk -v of=" ${(j: :)more} " 'index(of, " " $2 " ") { print $1 }')); all+=($more)
  done
  (( ${#all} )) && kill -TERM $all 2>/dev/null
  return 0 # one of them may have ended by itself meanwhile
}

# The test classes that files declare or add to.
classes_of() { LC_ALL=C sed -nE 's/^(@MainActor )?(final )?class ([A-Za-z0-9_]+) *: *[A-Za-z0-9_]*(XCTestCase|Tests).*/\3/p; s/^(@MainActor )?extension ([A-Za-z0-9_]+Tests)[ :{].*/\2/p' "$@"; }

# `share_out <processes> <folder> <classes that stay in the first> <times.tsv>…`: gives each test of <folder>/expected.tsv to a process, the
# longest first and each to the one with the least so far, by how long they took (a later file counts over an earlier one; a test nobody
# has timed counts a twentieth of a second). A class is one piece, unless it is longer than half a process, or only some of its tests are
# wanted (<folder>/all.tsv, when there, has them all): then each of its tests is.
# Writes <folder>/<n>.list (what to hand the runner) and <folder>/assigned.tsv (test and process).
share_out() {
  local n="$1" out="$2" plain="$3"; shift 3
  LC_ALL=C awk -F'\t' -v n="$n" -v out="$out" -v plain="$plain" '
    BEGIN {
      OFS = FS; split(plain, p, " "); for (i in p) stays[p[i]] = 1
      while ((getline line < (out "/all.tsv")) > 0) { split(line, one, FS); has[one[1]]++ }
    }
    FILENAME != ARGV[ARGC - 1] { t[$1, $2] = $3; next }
    { s = (($1, $2) in t ? t[$1, $2] : 0.05) + 0.002; cost[$1, $2] = s; sum[$1] += s; total += s; asked[$1]++; tests[$1] = tests[$1] " " $2 }
    function give(what, class, test, to,   k, i, one) {
      print what > (out "/" to ".list")
      if (test != "") { print class, test, to > (out "/assigned.tsv"); return }
      k = split(tests[class], one, " "); for (i = 1; i <= k; i++) print class, one[i], to > (out "/assigned.tsv")
    }
    END {
      for (c in sum) {
        entire = !(c in has) || has[c] == asked[c]
        if (c in stays && entire) { load[1] += sum[c]; give(c, c, "", 1) }
        else if (entire && (n == 1 || sum[c] < total / n / 2)) { w[c] = sum[c]; of[c] = c }
        else {
          k = split(tests[c], one, " ")
          for (i = 1; i <= k; i++) {
            u = c "/" one[i]
            if (c in stays) { load[1] += cost[c, one[i]]; give(u, c, one[i], 1) } else { w[u] = cost[c, one[i]]; of[u] = c; test[u] = one[i] }
          }
        }
      }
      while (1) {
        best = ""; for (u in w) if (best == "" || w[u] > w[best] || (w[u] == w[best] && u < best)) best = u
        if (best == "") break
        b = 1; for (i = 2; i <= n; i++) if (load[i] + 0 < load[b] + 0) b = i
        load[b] += w[best]; give(best, of[best], test[best], b); delete w[best]
      }
    }' "$@" "$out/expected.tsv"
}

# What logs say of each test. A line may begin with what the app was just writing.
reported() {
  LC_ALL=C grep -ahoE "Test [Cc]ase '-\[[^] ]+ [^] ]+\]' (passed|failed|skipped) \([0-9.]+ seconds\)" "$@" \
    | LC_ALL=C sed -E "s/^Test [Cc]ase '-\[([^] ]*\.)?([^] .]+) ([^] ]+)\]' ([a-z]+) \(([0-9.]+) seconds\)$/\2$TAB\3$TAB\4$TAB\5/"
}

# What a log says of the build and the tests that went wrong. What the app and its Core Data log meanwhile is left out: the tests that
# break a store on purpose make hundreds of such lines, and they hid the one that counted (round 41).
errors_in() {
  LC_ALL=C grep -ahE "(^|: )(error|fatal error): |Fatal error: |xcodebuild: error|Testing failed|\*\* (TEST )?(BUILD|TEST|EXECUTE) FAILED" "$@" \
    | LC_ALL=C grep -vE '^CoreData: |^[0-9]{4}-[0-9-]+ [0-9:.+-]+ [A-Za-z]+\[[0-9]+:[0-9a-f]+\] ' | LC_ALL=C awk '!seen[$0]++' | head -120
}

# Anywhere in a line: these words too may stand behind what the app was just writing.
CRASHED="Restarting after unexpected exit|Early unexpected exit|[Tt]est runner .*(exited|hung)|[Tt]est crashed with signal"
has_crashed() { LC_ALL=C grep -aqE "$CRASHED" "$1"; }

# XCTest's last count in a log: "Executed 1449 tests, with 39 tests skipped and 1 failure".
executed() { LC_ALL=C grep -aoE 'Executed [0-9]+ tests?, with ([0-9]+ tests? skipped and )?[0-9]+ failures?' "$1" | tail -1; }
# `went_through <number> <log>`: whether the process came to the end of so many tests. What its log does not tell of one was lost in the log
# then, and is no crash: on 1.0.5's push a word of the system's audio stood in the middle of a result, in a process that had a failure too.
went_through() { [[ "$(executed "$2")" == "Executed $1 test"[s,]* ]]; }

# `judge <folder> <process>…`: reads each process's <n>.log and <n>.exit against what it was given (assigned.tsv), and fills
#   failures     "Class/test" of each that failed
#   unreported   of each that nothing was said of although its process went through all of its tests (a line torn by another; run again it
#                says so)
#   wrong        everything that no second try mends: a crash, a process that ended badly for no reason given, a test reported twice
#   told         the files with what each process's log says of its tests, <folder>/<n>.tsv: everything else is read from them
# At the end every test asked for must be one that passed, failed or was not reported. The lists before that hold what is wrong, and a list
# is empty too when something could not be read or written (a full disk): that must never look like a run without a failure.
judge() {
  local run="$1" p code one good all; shift
  local -a left began lines
  failures=(); unreported=(); wrong=(); told=(/dev/null "$run/"${^@}.tsv)
  for p in "$@"; do
    code=none; [[ -s "$run/$p.exit" ]] && code=$(<"$run/$p.exit")
    reported "$run/$p.log" > "$run/$p.tsv"
    left=(${(f)"$(comm -23 <(awk -F'\t' -v p="$p" '$3 == p { print $1 "/" $2 }' "$run/assigned.tsv" | sort) \
                           <(awk -F'\t' '{ print $1 "/" $2 }' "$run/$p.tsv" | sort -u))"})
    all=$(awk -F'\t' -v p="$p" '$3 == p' "$run/assigned.tsv" | wc -l | tr -d ' ')
    if [[ "$code" == 0 ]] && ! has_crashed "$run/$p.log"; then
      unreported+=($left)
    elif has_crashed "$run/$p.log" || { (( ${#left} )) && ! went_through "$all" "$run/$p.log"; }; then
      # Begun and never ended: what it was doing when it crashed.
      began=(); for one in $left; do LC_ALL=C grep -aqF "${one%%/*} ${one##*/}]' started" "$run/$p.log" && began+=($one); done
      wrong+=("a crash in process $p (exit $code)$( (( ${#began} )) && print -- " during ${(j:, :)began[1,3]}")$( (( ${#left} )) && print -- ", ${#left} not reported"): $run/$p.log")
    elif unreported+=($left); ! grep -q "${TAB}failed${TAB}" "$run/$p.tsv" && { (( ! ${#left} )) || [[ "$(executed "$run/$p.log")" == *" 0 failures" ]]; }; then
      wrong+=("process $p ended with $code and names no failure: $run/$p.log")
    fi
  done
  failures=(${(f)"$(awk -F'\t' '$3 == "failed" { print $1 "/" $2 }' "${told[@]}" | sort -u)"})
  lines=(${(f)"$(cut -f1,2 "${told[@]}" | sort | uniq -d | tr '\t' '/')"})
  (( ${#lines} )) && wrong+=("reported twice: ${(j:, :)lines[1,20]}")
  lines=(${(f)"$(comm -13 <(cut -f1,2 "$run/expected.tsv" | sort -u) <(cut -f1,2 "${told[@]}" | sort -u) | tr '\t' '/')"})
  (( ${#lines} )) && wrong+=("ran without being asked for: ${(j:, :)lines[1,20]}")
  lines=(${(f)"$(comm -13 <(cut -f1,2 "$run/assigned.tsv" | sort -u) <(cut -f1,2 "$run/expected.tsv" | sort -u) | tr '\t' '/')"})
  (( ${#lines} )) && wrong+=("given to no process: ${(j:, :)lines[1,20]}")
  good=$(awk -F'\t' '{ all[$1, $2]; if ($3 != "passed" && $3 != "skipped") bad[$1, $2] } END { for (t in all) if (!(t in bad)) n++; print n + 0 }' "${told[@]}")
  all=$(sort -u "$run/expected.tsv" | wc -l | tr -d ' ')
  (( ${#wrong} )) || (( all > 0 && good + ${#failures} + ${#unreported} == all )) \
    || wrong+=("it does not add up: ${good:-0} passed, ${#failures} failed and ${#unreported} not reported, of ${all:-0} tests (is the disk full?): $run")
  return 0
}

# "3593 tests, 0 failures, 40 skipped" of what judge read.
tally() {
  awk -F'\t' '{ n[$3]++; all++ } END { printf "%d tests, %d failures", all, n["failed"]; if (n["skipped"]) printf ", %d skipped", n["skipped"] }' "${told[@]}"
}

# ---- where a run stands: a test that hangs is named ----
zmodload zsh/datetime zsh/zselect; zmodload -F zsh/stat b:zstat

# The last thing a log says of a test, "Class/test<tab>started|passed|failed|skipped"; nothing before the first.
last_word() {
  LC_ALL=C grep -ahoE "Test [Cc]ase '-\[[^] ]+ [^] ]+\]' (started|passed|failed|skipped)" "$1" 2>/dev/null | tail -1 \
    | LC_ALL=C sed -E "s/^.*\[([^] ]*\.)?([^] .]+) ([^] ]+)\]' ([a-z]+)$/\2\/\3$TAB\4/"
}
standing() { # <what last_word said>, for people
  case "$1" in
    "") print -- "before its first test" ;;
    *started) print -- "in ${1%%$TAB*}" ;;
    *) print -- "after ${1%%$TAB*}" ;;
  esac
}

# `tell_of_silence <suite> <log>…`: beside a run, in the background. Says so on stderr when one of its processes has been at the same place
# for HITLIST_TEST_QUIET seconds (180; the longest of core's and the Mac's takes under a minute), once for each place. Before its first test
# it is building or starting for as long as its log grows, and it has ended when its <n>.exit is there. This loop ends with the script that
# began it, if that does not end it first. Since when each is where it is stands in <n>.at, for `underway`.
tell_of_silence() {
  local name="$1" log word i quiet="${HITLIST_TEST_QUIET:-180}" ; shift
  local -a had since said at; (( $# )) || return 0
  while kill -0 $$ 2>/dev/null; do
    zselect -t $(( quiet < 20 ? 50 : 500 ))
    for i in {1..$#}; do
      log="${@[i]}"; [[ -e "$log" && ! -s "${log:r}.exit" ]] || continue
      word="$(last_word "$log")"; at=(); [[ -n "$word" ]] || zstat -A at +mtime "$log"
      if [[ -z "${since[i]:-}" || "$word$at" != "${had[i]:-}" ]]; then
        had[i]="$word$at"; since[i]=$EPOCHSECONDS; said[i]=0; print -r -- "$word$TAB$EPOCHSECONDS" > "${log:r}.at"
      elif (( ! said[i] && EPOCHSECONDS - since[i] >= quiet )); then
        said[i]=1
        print -u2 -r -- "▸ $name: for $(( EPOCHSECONDS - since[i] )) s now $(standing "$word"). Is macOS asking something on the screen? The log: $log"
      fi
    done
  done
}

# For whoever answers Ctrl-C: nothing stops it any more, nor what it starts. (Without POSIX_TRAPS a `$(…)` would hear signals again, and a
# script above that stops everything under it cut the answer short.)
deaf() { setopt POSIX_TRAPS; trap '' INT TERM HUP; }

# `underway <log>…`: where each process that had not ended was, the one that was there longest first.
underway() {
  local log word since
  for log in "$@"; do
    [[ -e "$log" ]] || continue
    word="$(last_word "$log")"; [[ -s "${log:r}.exit" && "$word" != *started ]] && continue
    since=""; [[ -s "${log:r}.at" ]] && since="$(<"${log:r}.at")"
    if [[ "$since" == "$word$TAB"<-> ]]; then since=$(( EPOCHSECONDS - ${since##*$TAB} )); else since=0; fi
    print -r -- "$since$TAB  $(standing "$word")$( (( since )) && print " for $since s"): $log"
  done | sort -rn | cut -f2-
}

# Logs and tables for whoever pinned a folder for them (GitHub hands it out after a failure).
keep_logs() {
  [[ -n "${HITLIST_TEST_LOGS:-}" ]] || return 0
  mkdir -p "$HITLIST_TEST_LOGS/$2" && cp "$1"/*.(log|tsv|list|txt|exit)(N) "$HITLIST_TEST_LOGS/$2/"
}
