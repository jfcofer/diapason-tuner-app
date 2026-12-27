#!/usr/bin/env bash
# Link check, line budgets, and ADR index consistency.
#
# Documentation rots silently: a link breaks, a budget is quietly exceeded, an ADR is written and
# never indexed. None of that fails a build unless something checks it, so this runs in
# `just verify` alongside the tests.

set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

if [[ -t 1 ]]; then
    RED=$'\033[31m'; GREEN=$'\033[32m'; DIM=$'\033[2m'; BOLD=$'\033[1m'; OFF=$'\033[0m'
else
    RED=''; GREEN=''; DIM=''; BOLD=''; OFF=''
fi

FAILURES=0
fail() { printf '  %s✗%s %s\n' "$RED" "$OFF" "$1"; [[ -n "${2:-}" ]] && printf '      %s%s%s\n' "$DIM" "$2" "$OFF"; FAILURES=$((FAILURES+1)); }
ok()   { printf '  %s✓%s %s\n' "$GREEN" "$OFF" "$1"; }

# ── Line budgets (AGENTS.md, adr/README.md, tasks/README.md state these) ──────
printf '\n%sLine budgets%s\n' "$BOLD" "$OFF"
check_budget() {
    local file="$1" budget="$2"
    [[ -f "$file" ]] || return 0
    local lines; lines=$(wc -l < "$file")
    if [[ $lines -gt $budget ]]; then
        fail "$file: $lines lines (budget $budget)" \
             "Budgets exist because these files are loaded into every agent's context."
    else
        ok "$file: $lines/$budget"
    fi
}
check_budget AGENTS.md 200
check_budget docs/agents/STATE.md 120
for adr in docs/adr/[0-9]*.md; do check_budget "$adr" 120; done
for task in docs/agents/tasks/T-*.md; do check_budget "$task" 150; done

# ── ADR index consistency ────────────────────────────────────────────────────
printf '\n%sADR index%s\n' "$BOLD" "$OFF"
missing=0
for adr in docs/adr/[0-9]*.md; do
    base="$(basename "$adr")"
    if ! grep -q "($base)" docs/adr/README.md; then
        fail "$base is not in the ADR index" "Add a row to docs/adr/README.md."
        missing=1
    fi
done
# And the reverse: an index row pointing at a file that does not exist.
while read -r linked; do
    [[ -f "docs/adr/$linked" ]] || { fail "ADR index links missing file: $linked"; missing=1; }
done < <(grep -oP '\]\(\K[0-9]{4}-[^)]+\.md' docs/adr/README.md 2>/dev/null)
[[ $missing -eq 0 ]] && ok "every ADR is indexed, and every indexed ADR exists"

# Status lines must be one of the documented values, then the decision date (adr/README.md).
badstatus=0
for adr in docs/adr/[0-9]*.md; do
    grep -qE '^\*\*Status:\*\* (Accepted|Proposed|Rejected|Superseded by \[?[0-9]{4}[^ ]*) · [0-9]{4}-[0-9]{2}-[0-9]{2}( |$)' "$adr" || {
        fail "$(basename "$adr"): missing or malformed Status line"; badstatus=1; }
done
[[ $badstatus -eq 0 ]] && ok "every ADR has a valid Status line"

# ── Relative links resolve ───────────────────────────────────────────────────
printf '\n%sRelative links%s\n' "$BOLD" "$OFF"
broken=0
while IFS=: read -r file link; do
    [[ -z "$link" ]] && continue
    target="$(dirname "$file")/${link%%#*}"
    [[ -e "$target" ]] || { fail "$file -> $link"; broken=$((broken+1)); }
done < <(
    find . -name '*.md' -not -path './.git/*' -not -path '*/build/*' -not -path '*/.dart_tool/*' \
        -not -path './target/*' -not -path '*/cargokit/*' -print0 |
    xargs -0 grep -oPH '\]\(\K(?!https?:|mailto:|#)[^)]+' 2>/dev/null
)
[[ $broken -eq 0 ]] && ok "all relative links resolve"

# ── Task files: front matter, and what "done" may leave open ─────────────────
# tasks/README.md defines the statuses. A done task may keep an unticked criterion only when the
# line says why it was closed; otherwise "done" means less than it claims.
printf '\n%sTask files%s\n' "$BOLD" "$OFF"
taskbad=0
front_matter() { awk 'NR==1 && $0=="---" {f=1; next} f && $0=="---" {exit} f' "$1"; }
for task in docs/agents/tasks/T-*.md; do
    base="$(basename "$task")"
    fm="$(front_matter "$task")"
    id="$(sed -n 's/^id: *//p' <<<"$fm")"
    status="$(sed -n 's/^status: *//p' <<<"$fm")"
    [[ "$base" == "${id}-"* ]] || { fail "$base: front matter id '${id}' does not match the file name"; taskbad=1; }
    case "$status" in
        todo|in-progress|blocked|done|abandoned) ;;
        *) fail "$base: status '${status}' is not one of todo|in-progress|blocked|done|abandoned"; taskbad=1 ;;
    esac
    # A blocked task says what would unblock it, or nobody knows when to pick it up (T-015).
    if [[ "$status" == blocked ]] && ! grep -q '^\*\*Blocked on' "$task"; then
        fail "$base is blocked but has no '**Blocked on …**' line" "Name what unblocks it, and since when."
        taskbad=1
    fi
    if [[ "$status" == "done" ]]; then
        # A criterion wraps onto indented lines; judge the whole item, report its first line.
        while read -r open; do
            fail "$base is done but leaves a criterion open without saying it was closed" "$open"
            taskbad=1
        done < <(awk '
            function flush() { if (item != "" && tolower(item) !~ /closed/) print head; item = "" }
            /^- \[ \]/      { flush(); head = $0; item = $0; next }
            item != "" && /^  +[^ ]/ { item = item " " $0; next }
                            { flush() }
            END             { flush() }' "$task")
    fi
done
# A parent (T-002) is split into slices (T-002a, T-002b). A parent still todo once a slice has
# started, or done while one is open, says something false about the work (T-010).
for task in docs/agents/tasks/T-[0-9][0-9][0-9]-*.md; do
    parent="$(front_matter "$task" | sed -n 's/^id: *//p')"
    parent_status="$(front_matter "$task" | sed -n 's/^status: *//p')"
    for child in docs/agents/tasks/"$parent"[a-z]-*.md; do
        [[ -f "$child" ]] || continue
        child_status="$(front_matter "$child" | sed -n 's/^status: *//p')"
        if [[ "$parent_status" == todo && "$child_status" != todo ]]; then
            fail "$(basename "$task") is todo, but its slice $(basename "$child") is $child_status" \
                 "Mark the parent in-progress."
            taskbad=1
        elif [[ "$parent_status" == "done" && "$child_status" != "done" && "$child_status" != "abandoned" ]]; then
            fail "$(basename "$task") is done, but its slice $(basename "$child") is $child_status" \
                 "Finish or abandon the slice, or reopen the parent."
            taskbad=1
        fi
    done
done
active="$(grep -oP 'docs/agents/tasks/\KT-[0-9a-z-]+\.md' docs/agents/STATE.md 2>/dev/null | head -1)"
if [[ -n "$active" && -f "docs/agents/tasks/$active" ]]; then
    active_status="$(front_matter "docs/agents/tasks/$active" | sed -n 's/^status: *//p')"
    if [[ "$active_status" == "done" || "$active_status" == "abandoned" ]]; then
        fail "STATE.md names $active as active, but it is $active_status" "Point STATE.md at the next task."
        taskbad=1
    fi
fi
# Every task STATE.md cites by its slug must exist: a slug promises a file the next agent will look
# for (T-012). A bare ID (`T-003`) may name a task not yet written; a branch (`feat/T-…`) is not a task.
while read -r cited; do
    [[ -f "docs/agents/tasks/${cited#docs/agents/tasks/}.md" ]] && continue
    fail "STATE.md cites $cited, but there is no such task file" \
         "Write the task file, or cite the bare ID until it exists."
    taskbad=1
done < <(grep -oP '(?<![\w/-])(?:docs/agents/tasks/)?T-[0-9]{3}[a-z]?-[a-z0-9]+(?:-[a-z0-9]+)*' \
    docs/agents/STATE.md 2>/dev/null | sort -u)
# A bare ID that STATE or an open task cites has a file, or a row in its parent's slice table: an ID
# with neither is planned nowhere (T-019). Closed tasks are history and may name planted examples.
living=(docs/agents/STATE.md)
for f in docs/agents/tasks/T-*.md; do
    grep -qE '^status:\s*(done|abandoned)\s*$' "$f" || living+=("$f")
done
while read -r cited; do
    compgen -G "docs/agents/tasks/${cited}-*.md" >/dev/null && continue
    grep -qE "^\| \`${cited}\` \|" docs/agents/tasks/T-*.md && continue
    fail "$cited is cited, but has no task file and no slice row" \
         "Write its task file, or add it as a row in its parent's slice table."
    taskbad=1
done < <(grep -ohP '\bT-[0-9]{3}[a-z]?\b' "${living[@]}" | sort -u)
[[ $taskbad -eq 0 ]] && ok "task front matter valid, done means done, parents track their slices, active task is open, cited tasks exist"

# ── Lifecycle matrix coverage (PLATFORM_AUDIO.md §5, T-002d) ─────────────────
# The M1 exit criterion is "every row of the lifecycle matrix". Each row says how its Tuner
# behaviour is proven, and this holds the column to it. A patrol row needs a test named for it and
# the run that passed it (CI has no device, so a name alone proves nothing). A manual row needs a
# device, an OS and a date. An open row needs a task that is still open. A deferred row needs a
# milestone after M1 that is not closed. A table line without an ID fails too, or it would never
# be checked at all.
printf '\n%sLifecycle matrix%s\n' "$BOLD" "$OFF"
matrix=docs/PLATFORM_AUDIO.md
lifecycle_test=apps/diapason/patrol_test/lifecycle_test.dart
# The ID pattern proves itself on a known test name first, as the TODO pattern does (T-010).
test_ids='^\s*(?:patrolTest\()?'"'"'\KL[0-9]+(?: L[0-9]+)*(?=:)'
if [[ "$(grep -oP "$test_ids" <<<"  patrolTest('L1 L2: home', (\$) {")" != "L1 L2" ]]; then
    fail "the lifecycle test-name pattern no longer extracts IDs" "Fix test_ids in tools/docs-check.sh."
fi
covered=" $(grep -oP "$test_ids" "$lifecycle_test" 2>/dev/null | tr '\n' ' ') "
run='[^,]+, [^,]+, [0-9]{4}-[0-9]{2}-[0-9]{2}'   # <device>, <OS>, <YYYY-MM-DD>
trim() { sed -E 's/^[[:space:]]+|[[:space:]]+$//g' <<<"$1"; }
matrixbad=0
rows=0
declare -A seen=()
while IFS= read -r line; do
    [[ "$line" == '|'* ]] || continue
    [[ "$line" =~ ^\|[[:space:]]*ID[[:space:]]*\| || "$line" =~ ^\|[-|[:space:]]+$ ]] && continue
    IFS='|' read -r _ id _ _ _ proof _ <<<"$line"
    id="$(trim "$id")"; proof="$(trim "$proof")"
    if [[ ! "$id" =~ ^L[0-9]+$ ]]; then
        fail "lifecycle matrix line has no ID (L<n>), so nothing checks it" "$line"
        matrixbad=1
        continue
    fi
    rows=$((rows + 1))
    if [[ -n "${seen[$id]:-}" ]]; then
        fail "lifecycle row $id appears twice" "IDs are permanent: give the new row the next number."
        matrixbad=1
    fi
    seen[$id]=1
    if [[ "$proof" =~ ^patrol:\ $run$ ]]; then
        if [[ "$covered" != *" $id "* ]]; then
            fail "lifecycle row $id says patrol, but no test in $lifecycle_test starts with it" \
                 "Name the test '$id: …', or say how the row is verified instead."
            matrixbad=1
        fi
    elif [[ "$proof" =~ ^manual:\ $run$ ]]; then
        :
    elif [[ "$proof" =~ ^open:\ (T-[0-9]{3}[a-z]?)$ ]]; then
        owner="${BASH_REMATCH[1]}"
        file="$(compgen -G "docs/agents/tasks/${owner}-*.md" | head -1)"
        status="$([[ -n "$file" ]] && front_matter "$file" | sed -n 's/^status: *//p')"
        if [[ -z "$file" ]]; then
            fail "lifecycle row $id is owed by $owner, which has no task file" "Write the task first."
            matrixbad=1
        elif [[ "$status" == "done" || "$status" == "abandoned" ]]; then
            fail "lifecycle row $id is still open, but $owner is $status" \
                 "Verify the row (patrol or manual), or hand it to an open task."
            matrixbad=1
        fi
    elif [[ "$proof" =~ ^deferred:\ M([0-9])$ ]]; then
        milestone="M${BASH_REMATCH[1]}"
        section="$(awk -v m="## $milestone " 'index($0, m) == 1 {f=1; next} f && /^## / {exit} f' docs/ROADMAP.md)"
        if [[ "${BASH_REMATCH[1]}" -le 1 ]]; then
            fail "lifecycle row $id is deferred to $milestone, but M1 is the milestone that needs every row"
            matrixbad=1
        elif ! grep -q "^## $milestone " docs/ROADMAP.md; then
            fail "lifecycle row $id is deferred to $milestone, which ROADMAP.md lacks"
            matrixbad=1
        elif grep -q '^\*\*Closed' <<<"$section"; then
            fail "lifecycle row $id is deferred to $milestone, which is already closed"
            matrixbad=1
        fi
    else
        fail "lifecycle row $id: '$proof' is not patrol: or manual: <device>, <OS>, <date>, open: T-###, or deferred: M#"
        matrixbad=1
    fi
done < <(awk '/^## 5\. Lifecycle matrix/ {f=1; next} f && /^## / {exit} f' "$matrix")
for id in $covered; do
    [[ -n "${seen[$id]:-}" ]] && continue
    fail "$lifecycle_test names $id, which is not a row of the matrix"
    matrixbad=1
done
if [[ $rows -eq 0 ]]; then
    fail "no rows read from the lifecycle matrix in $matrix" "Its heading or table layout changed."
elif [[ $matrixbad -eq 0 ]]; then
    ok "$rows lifecycle rows, each proven, owed by an open task, or deferred to a later milestone"
fi

# ── Lint suppressions (AGENTS.md §3.2, adr/0018) ─────────────────────────────
# The gate means nothing if a lint can be switched off where it fires. The single audited home for
# unavoidable lossy casts is dsp/src/convert.rs; generated and vendored code is not ours to judge.
printf '\n%sLint suppressions%s\n' "$BOLD" "$OFF"
suppressed=0
while IFS= read -r hit; do
    fail "lint suppressed; fix the cause (adr/0018 names the one exception)" "$hit"
    suppressed=1
done < <(
    git grep -n -E '#!?\[(allow|expect)\(|cfg_attr\(.*\b(allow|expect)\(' -- '*.rs' \
        ':!rust/crates/dsp/src/convert.rs' ':!**/frb_generated*.rs' 2>/dev/null
    # A [lints] level of "allow" switches a lint off for a whole crate: the option adr/0018 rejected.
    git grep -n -E '"(allow|expect)"' -- '*Cargo.toml' ':!**/cargokit/**' 2>/dev/null
    git grep -n -E '//[[:space:]]*ignore(_for_file)?:' -- '*.dart' \
        ':!*.g.dart' ':!*.freezed.dart' ':!*frb_generated*' \
        ':!packages/audio_engine/lib/src/rust/**' ':!packages/audio_engine/cargokit/**' 2>/dev/null
)
[[ $suppressed -eq 0 ]] && ok "no #[allow]/#[expect] or // ignore: outside the audited module"

# ── Forced recursive deletes (AGENTS.md §8) ──────────────────────────────────
# The agents' own rules deny the command by prefix, which says nothing about a script that runs it:
# four did (T-037). Any order and any spelling of the two flags counts.
printf '\n%sForced deletes%s\n' "$BOLD" "$OFF"
forced_delete='\brm\s+(?=(?:-\S+\s+)*-(?:[a-zA-Z]*[rR]|-recursive))(?=(?:-\S+\s+)*-(?:[a-zA-Z]*f|-force))'
# Spelled with ~ for rm, so that this file passes its own scan.
planted="$(printf '%s\n' '~ -rf x' '~ -fr x' '~ -r -f x' '~ --force -R x' '~ -r -- x' '~ -f x' 'chmod -Rf x' | sed 's/~/rm/')"
if [[ "$(grep -cP "$forced_delete" <<<"$planted")" -ne 4 ]]; then
    fail "the forced-delete pattern no longer tells the forms apart" "Fix forced_delete in tools/docs-check.sh."
fi
forced="$(git grep --untracked -nP "$forced_delete" -- '*.sh' '*.yml' '*.rb' justfile ':!**/cargokit/**' 2>&1)"
forced_rc=$?
if [[ $forced_rc -eq 1 ]]; then
    ok "no script, recipe or workflow forces a recursive delete"
elif [[ $forced_rc -eq 0 ]]; then
    while IFS= read -r hit; do
        fail "forced recursive delete" "$hit"
    done <<<"$forced"
else
    fail "the forced-delete scan could not run" "$forced"
fi

# ── Task IDs referenced in code must exist ───────────────────────────────────
printf '\n%sTask references%s\n' "$BOLD" "$OFF"
# A broken pattern matches nothing and passes silently, which is how this check was dead until
# T-010. So the pattern proves itself on a known line before it is trusted on the tree.
todo_id='TODO\(\K[^)]*'
if [[ "$(grep -oP "$todo_id" <<<'// TODO(T-123): x')" != "T-123" ]]; then
    fail "the TODO pattern no longer extracts a task ID" "Fix todo_id in tools/docs-check.sh."
fi
# `git grep -P` needs a git built with PCRE (Apple's is not). Exit 1 only means "no match"; anything
# above it means the scan never ran, which must not read as a pass. Untracked files are scanned
# too, so a local verify sees a new file before CI does.
unknown=0
todo_hits="$(git grep --untracked -h -o -P "$todo_id" -- '*.dart' '*.rs' '*.kt' '*.kts' '*.swift' \
    ':!**/cargokit/**' ':!**/frb_generated*' 2>&1)"
todo_rc=$?
if [[ $todo_rc -gt 1 ]]; then
    fail "the TODO scan could not run" "$todo_hits"
    unknown=1
    todo_hits=''
fi
while read -r id; do
    [[ -z "$id" ]] && continue
    # T-0xx is the documented placeholder for "a task that does not exist yet".
    [[ "$id" == "T-0xx" ]] && continue
    if [[ ! "$id" =~ ^T-[0-9]{3}[a-z]?$ ]] || ! compgen -G "docs/agents/tasks/${id}-*.md" >/dev/null; then
        fail "TODO references unknown task '$id'" "Create the task file, or use T-0xx for 'not yet scheduled'."
        unknown=1
    fi
done < <(sort -u <<<"$todo_hits")
[[ $unknown -eq 0 ]] && ok "every TODO names a real task (or T-0xx)"

# ── Paths in living docs must exist ──────────────────────────────────────────
printf '\n%sPaths in docs%s\n' "$BOLD" "$OFF"
# Markdown links were checked and backticked paths were not, so docs named a baseline directory and
# a BOOTSTRAP.md that did not exist while this script passed (T-025). The root README was left out,
# and went on saying that no code existed (T-031). A path counts if git knows it,
# so a clean clone and a built tree agree. `adr/0028` is shorthand for its file.
# What an agent is told is a living doc too: one was told to test against a fake that never existed (T-040).
agent_files=(.claude/agents/*.md .agents/skills/*/SKILL.md)
# What may be named before it exists. An entry that comes to exist fails below, so the list shrinks.
planned_paths=(
    GEMINI.md                  # Gemini CLI's default file name, which we do not use (T-015)
)
is_planned() {
    local entry
    for entry in "${planned_paths[@]}"; do [[ "$1" == "$entry" ]] && return 0; done
    return 1
}
git_knows() {
    local found
    found="$(git ls-files --cached --others --exclude-standard -- "$@")"
    [[ -n "$found" ]]
}
path_exists() {
    if [[ "$1" =~ ^[A-Z_]+\.md$ ]]; then
        git_knows "$1" ":(glob)**/$1"
    else
        git_knows "$1" "$1-*" "docs/$1" "docs/$1-*"
    fi
}
# Print the paths named in file $1 that do not exist.
missing_paths() {
    local token
    while read -r token; do
        [[ "$token" == *###* ]] && continue                   # the `T-###` placeholder, not an anchor
        token="${token%/}"
        token="${token%%#*}"
        case "$token" in
            *[\*\<\>\{\}\$\(\)=,\|:]*|*…*) continue ;;  # a pattern or a command, not a path
            apps/*|packages/*|rust/*|tools/*|docs/*|fixtures/*|.github/*|.claude/*|.agents/*|.gemini/*|agents/*|adr/*) ;;
            *) [[ "$token" =~ ^[A-Z_]+\.md$ ]] || continue ;;
        esac
        is_planned "$token" || path_exists "$token" || printf '%s\n' "$token"
    done < <(grep -oP "\x60\K[^\x60[:space:]]+(?=\x60)" "$1")
}
# It proves itself on a planted file first, or a broken pattern would pass everything (T-010).
planted="$(mktemp)"
printf '%s\n' '~tools/docs-check.sh~ ~tools/no-such-file.sh~ ~docs/BOOTSTRAP.md~ ~BOOTSTRAP.md~' \
    '~AGENTS.md~ ~adr/0028~ ~adr/9999~ ~docs/adr/0028~ ~tools/~ ~rust/crates/*/src~ ~a/b.rs~ ~docs/T-###-x.md~' \
    | tr '~' '\140' >"$planted"
want=$'tools/no-such-file.sh\ndocs/BOOTSTRAP.md\nBOOTSTRAP.md\nadr/9999'
if [[ "$(missing_paths "$planted")" != "$want" ]]; then
    fail "the path check no longer tells real paths from missing ones" "Fix missing_paths in tools/docs-check.sh."
fi
rm -f "$planted"
stalepaths=0
for doc in README.md docs/*.md AGENTS.md CLAUDE.md tools/README.md docs/agents/STATE.md docs/agents/CONTEXT_SYSTEM.md \
    docs/agents/GLOSSARY.md docs/adr/README.md docs/agents/tasks/README.md docs/agents/journal/README.md \
    "${agent_files[@]}"; do
    while read -r name; do
        [[ -z "$name" ]] && continue
        fail "$doc names $name, which does not exist" \
             "Fix the doc. If it is planned, add it to planned_paths in tools/docs-check.sh."
        stalepaths=1
    done < <(missing_paths "$doc")
done
# Code cites docs too, and that is where the BOOTSTRAP.md lived. Exit 1 is "no match"; above it, the
# scan never ran, which must not read as a pass.
cited="$(git grep --untracked -ohE 'docs/[A-Za-z0-9_./-]+\.md' -- '*.dart' '*.rs' '*.kt' '*.kts' '*.sh' justfile \
    ':!tools/docs-check.sh' ':!tools/pr-check.sh' ':!**/cargokit/**' ':!**/frb_generated*' 2>&1)"
cited_rc=$?
if [[ $cited_rc -gt 1 ]]; then
    fail "the scan of docs cited in code could not run" "$cited"
    stalepaths=1
    cited=''
fi
while read -r name; do
    [[ -z "$name" ]] && continue
    path_exists "$name" && continue
    fail "code cites $name, which does not exist"
    stalepaths=1
done < <(sort -u <<<"$cited")
for entry in "${planned_paths[@]}"; do
    [[ "$entry" == GEMINI.md ]] && continue
    path_exists "$entry" || continue
    fail "$entry is in planned_paths, but now exists" "Remove it from tools/docs-check.sh."
    stalepaths=1
done
[[ $stalepaths -eq 0 ]] && ok "every path a living doc names exists, or is planned; every doc cited in code exists"

# ── Code names in living docs must exist in the code ─────────────────────────
printf '\n%sCode names in docs%s\n' "$BOLD" "$OFF"
# A doc that names a constant or a `Type::member` the code no longer has describes code that is
# gone: d009555 dropped NEW_NOTE_CLARITY while AUDIO_ENGINE.md and ADR 0029 still set it (T-015).
# Living docs only: ADRs and the journal record the past by design. PLATFORM_AUDIO.md names platform APIs
# (Android permissions, AAudio constants) that are not ours to define, so only its backends are judged: it
# listed two that never existed (T-043). A plain type name may be Flutter's, or a widget still to be built,
# except a fake or a backend: those are always ours.
tick=$'\x60'
code_name="${tick}\\K([A-Z][A-Z0-9]*_[A-Z0-9_]+|Fake[A-Z][A-Za-z0-9]+|[A-Z][A-Za-z0-9]*Backend|[A-Z][A-Za-z0-9]*::[A-Za-z_][A-Za-z0-9_]*)(?=[${tick}(])"
sample="needs ${tick}AFTER_NOTE_CLARITY${tick}, ${tick}Observation::Holding${tick}, ${tick}FakeThing${tick}, ${tick}NoSuchBackend${tick}."
if [[ "$(grep -oP "$code_name" <<<"$sample")" \
    != $'AFTER_NOTE_CLARITY\nObservation::Holding\nFakeThing\nNoSuchBackend' ]]; then
    fail "the code-name pattern no longer extracts names" "Fix code_name in tools/docs-check.sh."
fi
stale=0
for doc in docs/*.md docs/agents/STATE.md "${agent_files[@]}"; do
    while read -r name; do
        [[ -z "$name" ]] && continue
        [[ "$doc" == docs/PLATFORM_AUDIO.md && "$name" != *Backend ]] && continue
        # Each part of `Type::member` must exist as a word outside the docs. Exit 1 is "absent";
        # anything above it means the scan never ran, which must not read as a pass.
        for part in ${name//::/ }; do
            git grep --untracked -qw -e "$part" -- . ':!docs' ':!*.md'
            rc=$?
            if [[ $rc -eq 1 ]]; then
                fail "$doc names ${tick}$name${tick}, which no code defines" \
                    "Update the doc to the code as it is, or restore the name."
                stale=1
            elif [[ $rc -gt 1 ]]; then
                fail "the code-name scan could not run on $doc"
                stale=1
            fi
        done
    done < <(grep -oP "$code_name" "$doc" | sort -u)
done
[[ $stale -eq 0 ]] && ok "every constant, fake, backend and Type::member a living doc names exists in the code"

# ── STATE is a snapshot, and agrees with itself (AGENTS.md §2, T-034) ─────────
# A PR number in STATE goes stale the moment anything merges, and session-start reads them live. An
# active task other than the first in "Next up" leaves a session two answers to what comes next.
printf '\n%sSTATE%s\n' "$BOLD" "$OFF"
state_section_task() { # FILE HEADING: the first task ID in that section, if any
    awk -v heading="## $2" '$0 == heading { on = 1; next } /^## / { on = 0 } on' "$1" |
        grep -oE 'T-[0-9]{3}[a-z]?' | head -1
}
state_problems() { # FILE: prints one line per problem
    grep -E '#[0-9]+' "$1" | grep -vF '**In flight:**' | sed 's/^/a PR number outside **In flight:**: /'
    local active next
    active="$(state_section_task "$1" 'Active task')"
    next="$(state_section_task "$1" 'Next up (in order)')"
    if [[ -n "$active" && -n "$next" && "$active" != "$next" ]]; then
        echo "active task $active is not the first in Next up ($next)"
    fi
}
# The rules must still fire, or a clean pass below proves nothing.
planted="$(mktemp)"
printf '## Active task\n\nT-002\n\n## Next up (in order)\n\n1. T-001\n\nMerged in #12.\n' >"$planted"
if [[ "$(state_problems "$planted" | wc -l)" -ne 2 ]]; then
    fail "the STATE rules no longer catch planted drift" "Fix state_problems in tools/docs-check.sh."
fi
printf '## Active task\n\nT-001\n\n## Next up (in order)\n\n1. T-001\n\n**In flight:** #12.\n' >"$planted"
if [[ -n "$(state_problems "$planted")" ]]; then
    fail "the STATE rules reject a clean STATE" "Fix state_problems in tools/docs-check.sh."
fi
rm -f "$planted"
problems="$(state_problems docs/agents/STATE.md)"
if [[ -n "$problems" ]]; then
    while IFS= read -r problem; do fail "STATE.md: $problem"; done <<<"$problems"
else
    ok "STATE.md names no merged PRs, and its active task is first in Next up"
fi

printf '\n'
if [[ $FAILURES -gt 0 ]]; then
    printf '%s✗ %d documentation problem(s)%s\n\n' "$RED" "$FAILURES" "$OFF"; exit 1
fi
printf '%s✓ docs consistent%s\n\n' "$GREEN" "$OFF"
