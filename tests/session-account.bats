#!/usr/bin/env bats
# session-account.bats
# Path: tests/session-account.bats
#
# Tests for the session-account.sh SessionStart hook: the record of the
# account each session runs as, and the warning when a resume changes it.
#
# Run: bats tests/session-account.bats

bats_require_minimum_version 1.5.0

HOOK="$BATS_TEST_DIRNAME/../.claude/hooks/session-account.sh"
REPO_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
SID="3f2a9c1e-7b4d-4e8a-9c6f-1a2b3c4d5e6f"

setup() {
    source "$BATS_TEST_DIRNAME/helpers.bash"
    require_cmd jq
    isolate_home
    unset CLAUDE_CONFIG_DIR
    export XDG_STATE_HOME="${HOME}/.local/state"
    LEDGER="${XDG_STATE_HOME}/claude-as/sessions"
    mkdir -p "${HOME}/.claude" "${HOME}/.claude-home"
    jq -n '{oauthAccount: {emailAddress: "me@work.example"}}' >"${HOME}/.claude.json"
    jq -n '{oauthAccount: {emailAddress: "me@home.example"}}' >"${HOME}/.claude-home/.claude.json"
}

# start <source> [home]: the hook as Claude Code runs it at a session start
# in <home> (default ~/.claude, with CLAUDE_CONFIG_DIR unset).
start() {
    local body
    body=$(jq -nc --arg id "${SID}" --arg s "$1" \
        '{session_id: $id, hook_event_name: "SessionStart", source: $s, cwd: "/x"}')
    if [[ -n ${2:-} ]]; then
        run env CLAUDE_CONFIG_DIR="$2" bash -c 'printf "%s" "$2" | bash "$1"' _ "$HOOK" "${body}"
    else
        run bash -c 'printf "%s" "$2" | bash "$1"' _ "$HOOK" "${body}"
    fi
}

@test "every start records the session's home and prints nothing" {
    start startup
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [[ $(cat "${LEDGER}") == "${SID}"$'\t'"${HOME}/.claude"$'\t'[0-9]* ]]
    start compact "${HOME}/.claude-home/"
    [ -z "$output" ]
    [ "$(tail -n 1 "${LEDGER}" | cut -f2)" = "${HOME}/.claude-home" ]
}

@test "a resume as another account names both and the way back" {
    start startup
    start resume "${HOME}/.claude-home"
    [ "$status" -eq 0 ]
    msg=$(jq -r .systemMessage <<<"$output")
    [ "$msg" = "This session last ran as me@work.example and now runs as me@home.example. To go back: /exit, then claude-as me@work.example -r ${SID}" ]
}

@test "a resume in the same home, or a first-seen session, says nothing" {
    start resume
    [ -z "$output" ]
    start resume
    [ -z "$output" ]
}

@test "two homes signed in to one account are not a switch" {
    jq -n '{oauthAccount: {emailAddress: "me@work.example"}}' >"${HOME}/.claude-home/.claude.json"
    start startup
    start resume "${HOME}/.claude-home"
    [ -z "$output" ]
}

@test "the latest start wins when a session moved more than once" {
    start startup "${HOME}/.claude-home"
    start resume
    [[ $output == *"last ran as me@home.example"* ]]
    start resume
    [ -z "$output" ]
}

@test "bad input never blocks a session" {
    for body in '' 'not json' '{"session_id":"../../x","source":"resume"}' '{"source":"resume"}'; do
        run bash -c 'printf "%s" "$2" | bash "$1"' _ "$HOOK" "${body}"
        [ "$status" -eq 0 ]
        [ -z "$output" ]
    done
    [ ! -e "${LEDGER}" ]
}

@test "an unwritable record never blocks a session" {
    mkdir -p "${XDG_STATE_HOME}"
    : >"${XDG_STATE_HOME}/claude-as"
    start startup
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "the record is trimmed to its newest lines once it grows past a megabyte" {
    mkdir -p "${LEDGER%/*}"
    awk 'BEGIN { for (i = 0; i < 30000; i++) printf "%036d\t/h\t1\n", i }' >"${LEDGER}"
    start startup
    [ "$(wc -l <"${LEDGER}" | tr -d ' ')" -eq 4000 ]
    [ "$(tail -n 1 "${LEDGER}" | cut -f1)" = "${SID}" ]
}

@test "the repo settings run it on every session start" {
    [ "$(jq -r '.hooks.SessionStart[] | select(.matcher == "") | .hooks[0].command' "${REPO_DIR}/.claude/settings.json")" = "~/.claude/hooks/session-account.sh" ]
}

# with_ids <home> <account id> <org id>: gives <home>'s login those ids.
with_ids() {
    local file="$1/.claude.json"
    [[ $1 == "${HOME}/.claude" ]] && file="${HOME}/.claude.json"
    jq --arg a "$2" --arg o "$3" '.oauthAccount.accountUuid = $a | .oauthAccount.organizationUuid = $o' \
        "${file}" >"${file}.tmp" && mv "${file}.tmp" "${file}"
}

@test "a start records the login's ids and its kind; a home with none records empty ids" {
    with_ids "${HOME}/.claude" acct-work org-work
    start startup
    [ "$(cut -f2,4,5,6 "${LEDGER}")" = "${HOME}/.claude"$'\t'acct-work$'\t'org-work$'\t'start ]
    start startup "${HOME}/.claude-home"
    [ "$(tail -n 1 "${LEDGER}" | awk -F'\t' '{ print NF "|" $4 $5 "|" $6 }')" = "6||start" ]
}

@test "a /login inside a home between two starts is a switch, though the path is the same" {
    with_ids "${HOME}/.claude" acct-work org-work
    with_ids "${HOME}/.claude-home" acct-home org-home
    start startup
    # ~/.claude now signed in as the other login.
    jq -n '{oauthAccount: {emailAddress: "me@home.example", accountUuid: "acct-home", organizationUuid: "org-home"}}' \
        >"${HOME}/.claude.json"
    start resume
    [ "$(jq -r .systemMessage <<<"$output")" = "This session last ran as another account, no longer signed in here, and now runs as me@home.example." ]
    # With the old login still in another home, it is named.
    jq -n '{oauthAccount: {emailAddress: "me@work.example", accountUuid: "acct-work", organizationUuid: "org-work"}}' \
        >"${HOME}/.claude-home/.claude.json"
    start startup "${HOME}/.claude-home"
    start resume
    [[ $(jq -r .systemMessage <<<"$output") == "This session last ran as me@work.example and now runs as me@home.example."* ]]
}

@test "a start in a home named after another login says so, alone or after a switch" {
    mkdir -p "${HOME}/.claude-me@work.example"
    jq -n '{oauthAccount: {emailAddress: "me@home.example"}}' >"${HOME}/.claude-me@work.example/.claude.json"
    start startup "${HOME}/.claude-me@work.example"
    [ "$(jq -r .systemMessage <<<"$output")" = "This home, ~/.claude-me@work.example, is signed in as me@home.example, not the account its name says (a /login inside it?): claude-as --tidy renames it." ]
    start resume
    start resume "${HOME}/.claude-me@work.example"
    msg=$(jq -r .systemMessage <<<"$output")
    [[ $msg == "This session last ran as me@work.example and now runs as me@home.example."*" This home, ~/.claude-me@work.example, is signed in"* ]]
}

@test "names a person chose, organization suffixes and any case are not misnamed" {
    mkdir -p "${HOME}/.claude-Me@Home.example-personal" "${HOME}/.claude-work"
    jq -n '{oauthAccount: {emailAddress: "me@home.example"}}' >"${HOME}/.claude-Me@Home.example-personal/.claude.json"
    jq -n '{oauthAccount: {emailAddress: "me@home.example"}}' >"${HOME}/.claude-work/.claude.json"
    start startup "${HOME}/.claude-Me@Home.example-personal"
    [ -z "$output" ]
    start startup "${HOME}/.claude-work"
    [ -z "$output" ]
}

@test "lines from before the ids still compare by home" {
    mkdir -p "${LEDGER%/*}"
    printf '%s\t%s\t1792000000\n' "${SID}" "${HOME}/.claude" >"${LEDGER}"
    start resume "${HOME}/.claude-home"
    [[ $(jq -r .systemMessage <<<"$output") == "This session last ran as me@work.example and now runs as me@home.example."* ]]
}

@test "claude-as's chosen line between two starts does not hide the switch" {
    with_ids "${HOME}/.claude" acct-work org-work
    with_ids "${HOME}/.claude-home" acct-home org-home
    start startup
    printf '%s\t%s\t1792000000\tacct-home\torg-home\tchosen\n' "${SID}" "${HOME}/.claude-home" >>"${LEDGER}"
    start resume "${HOME}/.claude-home"
    [ "$status" -eq 0 ]
    [[ $(jq -r .systemMessage <<<"$output") == "This session last ran as me@work.example and now runs as me@home.example."* ]]
}

@test "one email in two organizations is two accounts" {
    jq -n '{oauthAccount: {emailAddress: "me@work.example", organizationName: "Acme", accountUuid: "acct-1", organizationUuid: "org-acme"}}' >"${HOME}/.claude.json"
    jq -n '{oauthAccount: {emailAddress: "me@work.example", organizationName: "Beta", accountUuid: "acct-1", organizationUuid: "org-beta"}}' >"${HOME}/.claude-home/.claude.json"
    start startup
    start resume "${HOME}/.claude-home"
    [ "$(jq -r .systemMessage <<<"$output")" = "This session last ran as me@work.example in Acme and now runs as me@work.example in Beta." ]
}

@test "the trim keeps a session's newest choice while it holds, and drops one taken back" {
    local other=11111111-2222-4333-8444-555555555555 pad
    mkdir -p "${LEDGER%/*}"
    printf '%s\t%s\t1\tacct-home\torg-home\tchosen\n' "${SID}" "${HOME}/.claude-home" >"${LEDGER}"
    printf '%s\t%s\t1\tacct-home\torg-home\tchosen\n' "${other}" "${HOME}/.claude-home" >>"${LEDGER}"
    # The other session started as another login afterwards: its choice is gone.
    printf '%s\t%s\t2\tacct-work\torg-work\tstart\n' "${other}" "${HOME}/.claude" >>"${LEDGER}"
    pad=$(head -c 300 /dev/zero | tr '\0' p)
    awk -v pad="${pad}" 'BEGIN { for (i = 0; i < 4500; i++) printf "f-%d\t/x\t3\t\t\tstart%s\n", i, pad }' >>"${LEDGER}"
    start startup "${HOME}/.claude-home"
    # The newest 4000 lines, and the one choice that still holds.
    [ "$(wc -l <"${LEDGER}")" -eq 4001 ]
    [ "$(head -n 1 "${LEDGER}" | cut -f1,6)" = "${SID}"$'\t'chosen ]
    ! grep -q "^${other}"$'\t' "${LEDGER}" || false
}
