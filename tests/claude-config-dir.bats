#!/usr/bin/env bats
# claude-config-dir.bats
# Path: tests/claude-config-dir.bats
#
# Claude Code moves its whole home, .claude.json included, to CLAUDE_CONFIG_DIR.
# These pin that the installer and the runtime scripts follow it, and that a
# machine without it sees byte-for-byte the same settings as before.
#
# Run: bats tests/claude-config-dir.bats

bats_require_minimum_version 1.5.0

setup() {
    source "$BATS_TEST_DIRNAME/helpers.bash"
    isolate_home
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    SETUP="${REPO_ROOT}/setup.sh"
}

assert_setup_ok() {
    if [ "$status" -ne 0 ]; then
        echo "setup.sh exited ${status}"
        echo "$output"
        false
    fi
}

# Every hook and statusline command in a settings file, one per line.
settings_commands() {
    jq -r '[.. | objects | .command? // empty] | .[]' "$1"
}

# bats file_tags=unit

@test "unset: config dir is ~/.claude and .claude.json sits beside it" {
    source "$SETUP"
    [ "$CLAUDE_DIR" = "${HOME}/.claude" ]
    [ "$CLAUDE_JSON" = "${HOME}/.claude.json" ]
    [ "$CLAUDE_DIR_REF" = "~/.claude" ]
}

@test "set under HOME: config dir, .claude.json and the ~ spelling follow it" {
    export CLAUDE_CONFIG_DIR="${HOME}/.claude-work/"
    source "$SETUP"
    [ "$CLAUDE_DIR" = "${HOME}/.claude-work" ]
    [ "$CLAUDE_JSON" = "${HOME}/.claude-work/.claude.json" ]
    [ "$CLAUDE_DIR_REF" = "~/.claude-work" ]
}

@test "set with repeated trailing slashes: all are trimmed, as setup.ps1 does" {
    export CLAUDE_CONFIG_DIR="${HOME}/.claude-work//"
    source "$SETUP"
    [ "$CLAUDE_DIR" = "${HOME}/.claude-work" ]
    [ "$CLAUDE_DIR_REF" = "~/.claude-work" ]
}

@test "set to HOME itself: commands use the absolute path" {
    export CLAUDE_CONFIG_DIR="${HOME}"
    source "$SETUP"
    [ "$CLAUDE_DIR_REF" = "${HOME}" ]
}

@test "set outside HOME: commands use the absolute path" {
    export CLAUDE_CONFIG_DIR="${BATS_TEST_TMPDIR}/elsewhere/cfg"
    source "$SETUP"
    [ "$CLAUDE_DIR_REF" = "${BATS_TEST_TMPDIR}/elsewhere/cfg" ]
}

@test "overwrite keeps the repo settings byte-identical when unset" {
    source "$SETUP"
    local dest="${BATS_TEST_TMPDIR}/settings.json"
    write_repo_settings "${REPO_ROOT}/.claude/settings.json" "$dest"
    cmp "${REPO_ROOT}/.claude/settings.json" "$dest"
}

@test "overwrite rewrites only command paths when set" {
    require_cmd jq
    export CLAUDE_CONFIG_DIR="${HOME}/.claude-work"
    source "$SETUP"
    local dest="${BATS_TEST_TMPDIR}/settings.json"
    write_repo_settings "${REPO_ROOT}/.claude/settings.json" "$dest"

    run settings_commands "$dest"
    [ "$status" -eq 0 ]
    [ -n "$output" ]
    ! grep -q '^~/\.claude/' <<<"$output" || false
    while IFS= read -r cmd; do
        [[ "$cmd" == "~/.claude-work/"* ]] || [[ "$cmd" != "~/"* ]]
    done <<<"$output"

    # Everything except the command strings is unchanged.
    diff <(jq 'del(.. | .command? // empty)' "${REPO_ROOT}/.claude/settings.json") \
        <(jq 'del(.. | .command? // empty)' "$dest")
}

@test "mcp-env-inject reads keys from the config dir" {
    export CLAUDE_CONFIG_DIR="${HOME}/.claude-work"
    mkdir -p "$CLAUDE_CONFIG_DIR"
    printf 'PROBE_FROM_CONFIG_DIR=yes\n' >"${CLAUDE_CONFIG_DIR}/mcp-keys.env"
    run "${REPO_ROOT}/bin/mcp-env-inject" sh -c 'printf "%s" "${PROBE_FROM_CONFIG_DIR:-missing}"'
    [ "$status" -eq 0 ]
    [ "$output" = "yes" ]
}

@test "a symlinked shell rc file stays a symlink across reruns" {
    mkdir -p "${HOME}/dotfiles"
    printf '# mine\nexport KEEP=1\n' >"${HOME}/dotfiles/bashrc"
    ln -s "${HOME}/dotfiles/bashrc" "${HOME}/.bashrc"
    export CLAUDE_CONFIG_SHELL=/bin/bash
    source "$SETUP"

    configure_proxy_path >/dev/null
    configure_proxy_path >/dev/null

    [ -L "${HOME}/.bashrc" ]
    grep -q '^export KEEP=1$' "${HOME}/dotfiles/bashrc"
    [ "$(grep -c '^# claude-code-config: claude launch shortcuts$' "${HOME}/dotfiles/bashrc")" -eq 1 ]
}

# bats test_tags=smoke
@test "install under CLAUDE_CONFIG_DIR never touches ~/.claude" {
    require_cmd python3
    require_cmd jq
    export CLAUDE_CONFIG_DIR="${HOME}/.claude-work"

    run "$SETUP" -y --no-mcp --no-opencode --no-proxy-path
    assert_setup_ok

    [ ! -e "${HOME}/.claude" ]
    [ ! -e "${HOME}/.claude.json" ]
    [ -L "${CLAUDE_CONFIG_DIR}/scripts/statusline.sh" ]
    [ "$(readlink "${CLAUDE_CONFIG_DIR}/scripts/statusline.sh")" = "${REPO_ROOT}/.claude/scripts/statusline.sh" ]
    [ "$(jq -r '.statusLine.command' "${CLAUDE_CONFIG_DIR}/settings.json")" = "~/.claude-work/scripts/statusline.sh" ]
    run settings_commands "${CLAUDE_CONFIG_DIR}/settings.json"
    ! grep -q '^~/\.claude/' <<<"$output" || false
}

# bats test_tags=smoke
@test "install without CLAUDE_CONFIG_DIR keeps the ~/.claude spelling" {
    require_cmd python3
    require_cmd jq

    run "$SETUP" -y --no-mcp --no-opencode --no-proxy-path
    assert_setup_ok

    [ "$(jq -r '.statusLine.command' "${HOME}/.claude/settings.json")" = "~/.claude/scripts/statusline.sh" ]
}

# An account home of claude-as: ~/.claude's items, linked.
account_home() {
    mkdir -p "${HOME}/.claude/hooks" "$1"
    echo '{"statusLine": {"type": "command", "command": "mine"}}' >"${HOME}/.claude/settings.json"
    ln -s "${HOME}/.claude/hooks" "$1/hooks"
    ln -s "${HOME}/.claude/settings.json" "$1/settings.json"
}

# bats test_tags=smoke
@test "install refuses an account home and changes neither it nor ~/.claude" {
    local name before
    for name in .claude-me@x.example .claude-linked; do
        account_home "${HOME}/${name}"
        before=$(cd "$HOME" && find . -exec ls -ld {} + && cat .claude/settings.json)
        CLAUDE_CONFIG_DIR="${HOME}/${name}" run "$SETUP" -y --no-mcp --no-opencode
        [ "$status" -eq 2 ] || { echo "${name}: ${status} ${output}"; false; }
        [[ "$output" == *"env -u CLAUDE_CONFIG_DIR ./setup.sh"* ]]
        [ "$before" = "$(cd "$HOME" && find . -exec ls -ld {} + && cat .claude/settings.json)" ]
    done
}

@test "an account home is known by its email or its links to ~/.claude, a separate profile is not" {
    source "$SETUP"
    mkdir -p "${HOME}/.claude-me@x.example"
    # There is no ~/.claude to share yet.
    ! is_account_home "${HOME}/.claude-me@x.example" || false
    account_home "${HOME}/.claude-linked"
    is_account_home "${HOME}/.claude-me@x.example"
    is_account_home "${HOME}/.claude-linked"
    # Custom CLAUDE_AS_SHARED with spaces and trailing slashes.
    local spaced="${BATS_TEST_TMPDIR}/my home"
    mkdir -p "${spaced}/.claude-shared/hooks" "${spaced}/.claude-acct"
    ln -s "${spaced}/.claude-shared/hooks" "${spaced}/.claude-acct/hooks"
    CLAUDE_AS_SHARED="${spaced}/.claude-shared//" is_account_home "${spaced}/.claude-acct//"
    ! CLAUDE_AS_SHARED="${spaced}/.claude-shared//" is_account_home "${spaced}/.claude-shared//" || false
    mkdir -p "${HOME}/.claude-work"
    ln -s "${REPO_ROOT}/.claude/hooks" "${HOME}/.claude-work/hooks"
    ! is_account_home "${HOME}/.claude-work" || false
    ! is_account_home "${HOME}/.claude" || false
}
