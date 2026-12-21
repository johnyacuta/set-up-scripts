#!/bin/sh
set -eu

script_dir=$(CDPATH= cd "$(dirname "$0")" && pwd)
setup_script=$script_dir/setup.sh
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/setup-tests.XXXXXX")
trap 'rm -rf "$test_dir"' 0
trap 'exit 1' HUP INT TERM

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

assert_line_once() {
    file=$1
    expected=$2
    count=$(awk -v line="$expected" '$0 == line { count++ } END { print count+0 }' "$file")
    [ "$count" -eq 1 ] || fail "Expected one '$expected' in $file, found $count"
}

run_setup() {
    HOME=$1 ZDOTDIR=$1 sh "$setup_script" --os "$2" > "$test_dir/setup.log" 2>&1 || {
        cat "$test_dir/setup.log" >&2
        fail "Setup failed for $2"
    }
}

check_profile() {
    [ -f "$1" ] || fail "Missing profile: $1"
    assert_line_once "$1" 'alias k=kubectl'
    assert_line_once "$1" 'alias kx=kubectx'
    assert_line_once "$1" 'gscb() {'
    assert_line_once "$1" 'gacp() {'
}

for os in macos windows; do
    home=$test_dir/$os
    mkdir -p "$home"
    printf '%s\n' '# Existing profile setting' > "$home/.bashrc"
    run_setup "$home" "$os"

    # Check paths individually so temporary directories may contain spaces.
    case $os in
        macos) check_profile "$home/.zshrc" ;;
        windows)
            check_profile "$home/.bashrc"
            check_profile "$home/.bash_profile"
            assert_line_once "$home/.bashrc" '# Existing profile setting'
            ;;
    esac

    cp -R "$home" "$test_dir/$os-before"
    run_setup "$home" "$os"
    case $os in
        macos) cmp -s "$home/.zshrc" "$test_dir/$os-before/.zshrc" || fail "macOS rerun changed profile" ;;
        windows)
            cmp -s "$home/.bashrc" "$test_dir/$os-before/.bashrc" || fail "Windows rerun changed .bashrc"
            cmp -s "$home/.bash_profile" "$test_dir/$os-before/.bash_profile" || fail "Windows rerun changed .bash_profile"
            ;;
    esac
    printf 'PASS: %s installation and repeat run\n' "$os"
done

home=$test_dir/existing
mkdir -p "$home"
printf '%s\n' 'alias kx=custom-kubectx' '# Keep this setting' > "$home/.zshrc"
run_setup "$home" macos
assert_line_once "$home/.zshrc" 'alias kx=custom-kubectx'
assert_line_once "$home/.zshrc" '# Keep this setting'
if grep -Fxq 'alias kx=kubectx' "$home/.zshrc"; then
    fail "Existing kx alias was duplicated"
fi
printf '%s\n' 'PASS: existing alias preserved'

home=$test_dir/upgrade
mkdir -p "$home"
printf '%s\n' '# Keep this setting' '# >>> setup-scripts kubernetes >>>' 'alias k=kubectl' '# <<< setup-scripts kubernetes <<<' > "$home/.zshrc"
run_setup "$home" macos
check_profile "$home/.zshrc"
assert_line_once "$home/.zshrc" '# Keep this setting'
printf '%s\n' 'PASS: older managed block upgraded'

home=$test_dir/malformed
mkdir -p "$home"
printf '%s\n' '# >>> setup-scripts shortcuts >>>' 'alias k=kubectl' > "$home/.zshrc"
cp "$home/.zshrc" "$test_dir/original"
if HOME=$home ZDOTDIR=$home sh "$setup_script" --os macos > "$test_dir/setup.log" 2>&1; then
    fail "Malformed block was accepted"
fi
cmp -s "$home/.zshrc" "$test_dir/original" || fail "Malformed profile was changed"
printf '%s\n' 'PASS: malformed block rejected without changes'
printf '%s\n' 'All tests passed.'
