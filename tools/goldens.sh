#!/usr/bin/env bash
# Golden tests: every test tagged `golden`, in every package that has one. They are drawn on the pinned CI
# runner, whose images are the ones committed (docs/adr/0048). A run on another machine is a hint, no more.
#
#   tools/goldens.sh check    compare them. In CI a failure leaves the new images in build/goldens, and the
#                             job uploads them
#   tools/goldens.sh update   fetch what CI drew for this branch's last commit, to look at and commit
#
# Never commit what `flutter test --update-goldens` draws on your own machine.

set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

mode="${1:-check}"

mapfile -t packages < <(grep -rlE "^@Tags\(\[.golden.\]\)" --include='*_test.dart' packages/*/test 2>/dev/null | cut -d/ -f1,2 | sort -u)
if [[ ${#packages[@]} -eq 0 ]]; then
    echo "✗ no test is tagged golden: a painted UI has lost its defence (docs/TESTING.md §3)" >&2
    exit 1
fi

# A folder for each package that failed: what ci.yml uploads.
drawn=build/goldens

# Replace the images of package $1 with the ones in directory $2, so that none outlives its test.
replace_images() {
    mkdir -p "$1/test/goldens"
    find "$1/test/goldens" -name '*.png' -delete
    cp "$2"/*.png "$1/test/goldens/"
}

check() {
    local failed=0 package
    for package in "${packages[@]}"; do
        echo "── $package"
        ( cd "$package" && flutter test --tags golden ) && continue
        failed=1
        [[ -n "${CI:-}" ]] || continue
        find "$package/test/goldens" -name '*.png' -delete 2>/dev/null
        ( cd "$package" && flutter test --tags golden --update-goldens )
        mkdir -p "$drawn/${package##*/}"
        cp "$package"/test/goldens/*.png "$drawn/${package##*/}/"
    done
    [[ $failed -eq 0 ]] && return 0
    if [[ -n "${CI:-}" ]]; then
        echo "✗ the goldens differ. If they should: just goldens-update, look at them, commit them."
    else
        echo "✗ the goldens differ here. Only CI's word counts (docs/adr/0048)."
    fi
    return 1
}

update() {
    local branch head run tmp package
    branch="$(git branch --show-current)"
    head="$(git rev-parse HEAD)"
    run="$(gh run list --workflow ci.yml --branch "$branch" --commit "$head" --limit 1 \
        --json databaseId --jq '.[0].databaseId // empty')" || return 1
    if [[ -z "$run" ]]; then
        echo "✗ CI has not run on ${head:0:7} of $branch. Push it and wait for the goldens job." >&2
        return 1
    fi
    tmp="$(mktemp -d)"
    if ! gh run download "$run" --name goldens --dir "$tmp"; then
        echo "✗ run $run has no new images: its goldens job passed, or is not done." >&2
        rm -r -- "$tmp"
        return 1
    fi
    for package in "${packages[@]}"; do
        [[ -d "$tmp/${package##*/}" ]] || continue
        replace_images "$package" "$tmp/${package##*/}"
    done
    rm -r -- "$tmp"
    git status --short -- 'packages/*/test/goldens'
    echo "Look at every one before you commit it."
}

case "$mode" in
    check)  check ;;
    update) update ;;
    *) echo "usage: tools/goldens.sh [check|update]" >&2; exit 1 ;;
esac
