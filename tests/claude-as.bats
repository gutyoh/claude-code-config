#!/usr/bin/env bats
# claude-as.bats
# Path: tests/claude-as.bats
#
# Tests for bin/claude-as: accounts found by the email they signed in with,
# one home each, everything but the login shared with ~/.claude.
# A stub claude stands in for Claude Code; it never reaches the network.
#
# Run: bats tests/claude-as.bats

bats_require_minimum_version 1.5.0

SCRIPT="$BATS_TEST_DIRNAME/../bin/claude-as"

setup() {
    source "$BATS_TEST_DIRNAME/helpers.bash"
    require_cmd jq
    isolate_home
    unset CLAUDE_AS CLAUDE_AS_HOMES CLAUDE_AS_SHARED CLAUDE_AS_SHARE CLAUDE_CONFIG_DIR CLAUDE_ENV_FILE
    # A session started by claude-as passes these on to the tests run in it.
    unset CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX CLAUDE_HOST_ALIAS ${!HERDR_@}
    unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_PROFILE
    unset CLAUDE_CODE_EXPERIMENTAL_CODE_MODE
    export XDG_STATE_HOME="${HOME}/.local/state"
    mkdir -p "${HOME}/.claude/projects" "${HOME}/.claude/skills" "${HOME}/.claude/hooks"
    echo '{}' >"${HOME}/.claude/settings.json"
    echo 'shared prompt' >"${HOME}/.claude/history.jsonl"
    stub_claude
    stub_ps
    stub_bin launchctl '[ "$*" = "getenv CLAUDE_CONFIG_DIR" ] && echo "${STUB_LAUNCHD:-}"; exit 0'
}

# ps: one process per home in STUB_LIVE (colon-separated) runs with it as its
# CLAUDE_CONFIG_DIR, as `ps eww` shows a process's environment.
stub_ps() {
    stub_bin ps <<'EOF'
if [[ $1 == -p ]]; then
    echo /opt/bin/claude
    exit 0
fi
IFS=: read -ra live <<<"${STUB_LIVE:-}"
n=100
for h in "${live[@]}"; do
    n=$((n + 1))
    [[ $* == *pid=* ]] && printf '%s ' "$n"
    if [[ -n $h && -n ${STUB_PS_LAST:-} ]]; then
        printf '/usr/bin/claude --resume x TERM=xterm HOME=/h CLAUDE_CONFIG_DIR=%s/\n' "$h"
    elif [[ -n $h ]]; then
        printf '/usr/bin/claude --resume x TERM=xterm CLAUDE_CONFIG_DIR=%s HOME=/h\n' "$h"
    fi
done
exit 0
EOF
}

# security: a Keychain in $HOME/keychain/<service>; argv goes to $HOME/security.argv
# and stdin to $HOME/security.stdin, so a test sees what a process listing would.
# STUB_KEYCHAIN_LOCKED=1 answers as a Keychain locked over SSH does (status 36).
stub_security() {
    stub_bin security <<'EOF'
printf '%s\n' "$*" >>"$HOME/security.argv"
kc=$HOME/keychain
mkdir -p "$kc"
[[ -z ${STUB_KEYCHAIN_LOCKED:-} ]] || exit 36
svc=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [[ ${args[i]} == -s ]] && svc=${args[i + 1]}; done
case $1 in
    find-generic-password)
        [[ -f $kc/$svc ]] || exit 44
        # STUB_KEYCHAIN_NO_SECRET=1: attributes read, secrets refused, as over SSH.
        if [[ " $* " == *" -w "* ]]; then
            [[ -z ${STUB_KEYCHAIN_NO_SECRET:-} ]] || exit 36
            cat "$kc/$svc"
        fi
        ;;
    delete-generic-password) [[ -f $kc/$svc ]] || exit 44; rm "$kc/$svc" ;;
    -i)
        line=$(cat)
        printf '%s\n' "$line" >>"$HOME/security.stdin"
        svc=$(sed -E 's/.* -s "([^"]*)".*/\1/' <<<"$line")
        secret=$(sed -E 's/.* -w "(.*)"$/\1/' <<<"$line" | sed -e 's/\\"/"/g' -e 's/\\\\/\\/g')
        # STUB_KEYCHAIN_CUT=<n> stores only the first n bytes, as a write cut short.
        [[ -z ${STUB_KEYCHAIN_CUT:-} ]] || secret=${secret:0:STUB_KEYCHAIN_CUT}
        printf '%s' "$secret" >"$kc/$svc"
        ;;
esac
EOF
    stub_bin uname 'echo Darwin'
}

# The Keychain service Claude Code names after a home's path.
service_of() {
    printf 'Claude Code-credentials-%s' "$(printf '%s' "$1" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -c1-8)"
}

# The stub: `auth status` and `auth login` act on the home it is given;
# `-p --resume <id>` finds a transcript the way Claude Code reports it;
# anything else prints the home and arguments it ran with.
stub_claude() {
    stub_bin claude <<'EOF'
home=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
acct=$home/.claude.json
[[ -n ${CLAUDE_CONFIG_DIR:-} ]] || acct=$HOME/.claude.json
if [[ $1 == auth && $2 == status ]]; then
    if jq -e '.oauthAccount.emailAddress' "$acct" >/dev/null 2>&1 && [[ ! -e $home/.signed-out ]]; then
        echo '{"loggedIn": true}'
    else
        echo '{"loggedIn": false}'
    fi
    exit 0
fi
if [[ $1 == auth && $2 == login ]]; then
    printf 'login %s\n' "${*:3}" >>"$HOME/logins"
    [[ -z ${STUB_LOGIN_FAIL:-} ]] || exit 1
    printf '{"token": "for %s"}' "${STUB_EMAIL:-$4}" >"$home/.credentials.json"
    jq --arg e "${STUB_EMAIL:-$4}" --arg t "${STUB_TYPE:-claude_pro}" --arg o "${STUB_ORG:-Org}" \
        '.oauthAccount = {emailAddress: $e, organizationType: $t, organizationName: $o, organizationUuid: ($o + "-id")}' \
        "$acct" >"$acct.tmp" && cat "$acct.tmp" >"$acct" && rm "$acct.tmp"
    exit 0
fi
if [[ $1 == -p && $2 == --resume ]]; then
    printf 'probe pane=%s\n' "${HERDR_ENV-}${HERDR_PANE_ID-}${HERDR_TAB_ID-}${HERDR_WORKSPACE_ID-}${HERDR_SOCKET_PATH-}" >>"$HOME/probes"
    if compgen -G "$home/projects/*/$3.jsonl" >/dev/null; then
        echo "Error: No deferred tool marker found in the resumed session."
    else
        echo "No conversation found with session ID: $3"
    fi
    exit 0
fi
if [[ $1 == --version ]]; then
    echo "${STUB_VERSION:-2.1.296} (Claude Code)"
    exit 0
fi
printf 'RAN set=%s home=%s args=%s\n' "${CLAUDE_CONFIG_DIR+1}" "${CLAUDE_CONFIG_DIR:-}" "$*"
printf 'ENV oauth=%s key=%s store=%s\n' "${CLAUDE_CODE_OAUTH_TOKEN-unset}" "${ANTHROPIC_API_KEY-unset}" "${CLAUDE_SECURESTORAGE_CONFIG_DIR-unset}"
printf 'RC prefix=%s\n' "${CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX-unset}"
printf 'PANE env=%s pane=%s\n' "${HERDR_ENV-unset}" "${HERDR_PANE_ID-unset}"
printf 'CONFIRMED=%s\n' "${CLAUDE_AS_CONFIRMED-unset}"
printf 'CODEMODE=%s\n' "${CLAUDE_CODE_EXPERIMENTAL_CODE_MODE-unset}"
printf 'DIALOG=%s\n' "${CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG-unset}"
EOF
}

# account <home> <email> [type] [org] [user tier]: a signed-in home.
account() {
    local home=$1 file
    mkdir -p "${home}"
    file="${home}/.claude.json"
    [[ ${home} == "${HOME}/.claude" ]] && file="${HOME}/.claude.json"
    jq -n --arg e "$2" --arg t "${3:-claude_pro}" --arg o "${4:-Org}" --arg u "${5:-}" \
        '{oauthAccount: {emailAddress: $e, organizationType: $t, organizationName: $o,
          organizationUuid: ($o + "-id"),
          userRateLimitTier: (if $u == "" then null else $u end)}}' >"${file}"
}

linked_home() {
    account "$@"
    local name
    for name in settings.json skills hooks projects; do
        ln -s "${HOME}/.claude/${name}" "$1/${name}"
    done
}

two_accounts() {
    account "${HOME}/.claude" me@work.example claude_team Acme default_claude_max_5x
    linked_home "${HOME}/.claude-home" me@home.example claude_max Personal default_claude_max_20x
}

@test "no arguments lists every account with its plan and organization" {
    two_accounts
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ ${output} == *"me@work.example"*"team/max_5x"*"Acme"*"~/.claude"* ]]
    [[ ${output} == *"me@home.example"*"max/max_20x"*"Personal"*"~/.claude-home"* ]]
    [[ ${output} != *'\~'* ]]
}

@test "only a path under HOME is shortened to ~" {
    account "${HOME}/.claude" me@work.example
    linked_home "${HOME}x" me@home.example
    CLAUDE_AS_HOMES="${HOME}/.claude:${HOME}x" run "$SCRIPT"
    [[ ${output} == *" ~/.claude"* ]]
    [[ ${output} == *" ${HOME}x"* ]]
}

@test "a plan Claude Code adds later shows without a change here" {
    account "${HOME}/.claude" a@x.example claude_ultra Org default_claude_ultra_50x
    account "${HOME}/.claude-b" b@x.example claude_team Org ""
    account "${HOME}/.claude-c" c@x.example claude_pro Org ""
    run "$SCRIPT"
    [[ ${output} == *"ultra/ultra_50x"* ]]
    [[ ${output} == *"b@x.example"*"team "* ]]
    [[ ${output} == *"c@x.example"*"pro "* ]]
}

@test "another tool's ~/.claude-* folder or a linked one is not a home" {
    two_accounts
    mkdir -p "${HOME}/.claude-code-router"
    ln -s "${HOME}/.claude-home" "${HOME}/.claude-alias"
    run "$SCRIPT"
    [[ ${output} != *"claude-code-router"* ]]
    [[ ${output} != *"claude-alias"* ]]
}

@test "a whole email, in any case, names its account" {
    two_accounts
    for who in me@home.example ME@HOME.EXAMPLE Me@Home.Example; do
        run "$SCRIPT" "${who}" -p hi
        [ "$status" -eq 0 ]
        [[ ${output} == *"home=${HOME}/.claude-home args=--dangerously-skip-permissions -p hi"* ]] || {
            echo "${who}: ${output}"
            return 1
        }
    done
}

@test "part of an email runs nothing and lists the whole emails it is part of" {
    two_accounts
    for who in me@ home.example HOME me; do
        run "$SCRIPT" "${who}" -p hi
        [ "$status" -eq 1 ]
        [[ ${output} != *RAN* ]] || {
            echo "${who}: ${output}"
            return 1
        }
        [[ ${output} == *"no account is '${who}'; name one by its whole email"* ]]
    done
    run "$SCRIPT" me@ -p hi
    [[ ${output} == *"me@work.example"* && ${output} == *"me@home.example"* ]]
    run "$SCRIPT" nobody -p hi
    [ "$status" -eq 1 ]
    [[ ${output} == *"no account is 'nobody'; run claude-as to list them"* ]]
}

@test "a name that runs one account keeps running it after another is added" {
    account "${HOME}/.claude" me@x.example claude_team Acme
    run "$SCRIPT" me@x.example -p hi
    [[ ${output} == *"RAN set= home= args=--dangerously-skip-permissions -p hi"* ]]
    linked_home "${HOME}/.claude-y" me@x.example.org claude_pro Other
    linked_home "${HOME}/.claude-z" ame@x.example claude_pro Other
    run "$SCRIPT" me@x.example -p hi
    [ "$status" -eq 0 ]
    [[ ${output} == *"RAN set= home= args=--dangerously-skip-permissions -p hi"* ]]
}

@test "one email in two organizations takes its /organization, /plan or /organization id" {
    account "${HOME}/.claude" me@x.example claude_team Acme default_claude_max_5x
    linked_home "${HOME}/.claude-x" me@x.example claude_pro Personal
    run "$SCRIPT" me@x.example -p hi
    [ "$status" -eq 1 ]
    [[ ${output} == *"names 2 accounts"* ]]
    [[ ${output} == *"me@x.example/team/max_5x (Acme, Acme-id, ~/.claude)"* ]]
    for who in me@x.example/acme me@x.example/team me@x.example/team/max_5x ME@X.EXAMPLE/Acme-ID; do
        run "$SCRIPT" "${who}" -p hi
        [[ ${output} == *"RAN set= home= args=--dangerously-skip-permissions -p hi"* ]] || {
            echo "${who}: ${output}"
            return 1
        }
    done
    run "$SCRIPT" me@x.example/pro -p hi
    [[ ${output} == *"home=${HOME}/.claude-x args=--dangerously-skip-permissions -p hi"* ]]
    # Part of an organization or plan is no name either.
    for who in me@x.example/acm me@x.example/tea me@x/pro; do
        run "$SCRIPT" "${who}" -p hi
        [ "$status" -eq 1 ]
        [[ ${output} != *RAN* ]]
    done
}

@test "~/.claude runs with CLAUDE_CONFIG_DIR unset, others with their exact path" {
    two_accounts
    CLAUDE_CONFIG_DIR="${HOME}/.claude-home" run "$SCRIPT" me@work.example doctor
    [[ ${output} == *"RAN set= home= args=--dangerously-skip-permissions doctor"* ]]
    CLAUDE_CONFIG_DIR="${HOME}/.claude" run "$SCRIPT" me@home.example doctor
    [[ ${output} == *"RAN set=1 home=${HOME}/.claude-home args=--dangerously-skip-permissions doctor"* ]]
}

@test "CLAUDE_AS chooses the account when claude options come first" {
    two_accounts
    CLAUDE_AS=me@home.example run "$SCRIPT" --continue
    [[ ${output} == *"home=${HOME}/.claude-home args=--dangerously-skip-permissions --continue"* ]]
    CLAUDE_AS=me@home.example run "$SCRIPT"
    [[ ${output} == *"home=${HOME}/.claude-home args=--dangerously-skip-permissions"* ]]
    run "$SCRIPT" --continue
    [ "$status" -eq 2 ]
    [[ ${output} == *"name the account first"* ]]
}

@test "an account starts as the claude shell function does: in bypass, unless a mode is named" {
    two_accounts
    run "$SCRIPT" me@home.example
    [[ ${output} == *"home=${HOME}/.claude-home args=--dangerously-skip-permissions"$'\n'* ]]
    for flag in -a --yolo --unsafe --bypass -adskp; do
        run "$SCRIPT" me@home.example "${flag}" --continue
        [[ ${output} == *"home=${HOME}/.claude-home args=--dangerously-skip-permissions --continue"$'\n'* ]] || {
            echo "${flag}: ${output}"
            return 1
        }
    done
    CLAUDE_AS=me@work.example run "$SCRIPT" --yolo
    [[ ${output} == *"RAN set= home= args=--dangerously-skip-permissions"$'\n'* ]]
    # Only first: a later -a is claude's own.
    run "$SCRIPT" me@home.example --continue -a
    [[ ${output} == *"args=--dangerously-skip-permissions --continue -a"* ]]
    # A mode named on the command line wins; bypass stays on Shift+Tab.
    run "$SCRIPT" me@home.example --permission-mode plan --continue
    [[ ${output} == *"args=--allow-dangerously-skip-permissions --permission-mode plan --continue"* ]]
    run "$SCRIPT" me@home.example --yolo --permission-mode=auto
    [[ ${output} == *"args=--allow-dangerously-skip-permissions --permission-mode=auto"$'\n'* ]]
    run "$SCRIPT" me@home.example --allow-dangerously-skip-permissions
    [[ ${output} == *"args=--allow-dangerously-skip-permissions --allow-dangerously-skip-permissions"$'\n'* ]]
    # After --, the words are a prompt.
    run "$SCRIPT" me@home.example -p -- --permission-mode
    [[ ${output} == *"args=--dangerously-skip-permissions -p -- --permission-mode"* ]]
}

@test "another account's credentials are dropped; a gateway's is named, never shown" {
    two_accounts
    CLAUDE_CODE_OAUTH_TOKEN=secret-value-1 ANTHROPIC_API_KEY=secret-value-2 \
        CLAUDE_SECURESTORAGE_CONFIG_DIR=/elsewhere ANTHROPIC_AUTH_TOKEN=secret-value-3 \
        run "$SCRIPT" me@home.example doctor
    [[ ${output} == *"ENV oauth=unset key=unset store=unset"* ]]
    [[ ${output} == *"warning: ANTHROPIC_AUTH_TOKEN set"* ]]
    [[ ${output} != *secret-value* ]]
    CLAUDE_CODE_OAUTH_TOKEN=secret-value-1 run "$SCRIPT" me@work.example doctor
    [[ ${output} == *"RAN set= home="*"ENV oauth=unset"* ]]
}

@test "--add gives the account a private home that shares all but the login" {
    account "${HOME}/.claude" me@work.example claude_team Acme
    jq '.projects = {"/repo": {hasTrustDialogAccepted: true, allowedTools: ["Bash"]},
                     "/new": {hasTrustDialogAccepted: false}}' "${HOME}/.claude.json" >"${HOME}/j"
    mv "${HOME}/j" "${HOME}/.claude.json"
    run "$SCRIPT" --add New@Home.example --sso
    [ "$status" -eq 0 ]
    local h="${HOME}/.claude-new@home.example"
    [ "$(file_mode "${h}")" = 700 ]
    for name in settings.json skills hooks projects; do
        [ "$(readlink "${h}/${name}")" = "${HOME}/.claude/${name}" ]
    done
    [ ! -e "${h}/history.jsonl" ]
    # Its own login, never a copy of the shared home's.
    [ "$(cat "${h}/.credentials.json")" = '{"token": "for New@Home.example"}' ]
    jq -e '.hasCompletedOnboarding == true' "${h}/.claude.json"
    jq -e '.projects == {"/repo": {"hasTrustDialogAccepted": true}}' "${h}/.claude.json"
    jq -e '.oauthAccount.emailAddress == "New@Home.example"' "${h}/.claude.json"
    [ "$(file_mode "${h}/.claude.json")" = 600 ]
    grep -qx 'login --email New@Home.example --sso' "${HOME}/logins"
    [[ ${output} == *"Ready: claude-as new@home.example"$'\n'* || ${output} == *"Ready: claude-as new@home.example" ]]
    run "$SCRIPT" new@home.example -p hi
    [[ ${output} == *"home=${h} args=--dangerously-skip-permissions -p hi"* ]]
}

@test "--add never reuses a folder that exists, and never numbers a retry" {
    account "${HOME}/.claude" me@work.example
    mkdir -p "${HOME}/.claude-b@x.example"
    echo mine >"${HOME}/.claude-b@x.example/notes"
    STUB_ORG="Big Co" run "$SCRIPT" --add b@x.example
    [ "$status" -eq 0 ]
    [ -f "${HOME}/.claude-b@x.example-big-co/.claude.json" ]
    [ "$(cat "${HOME}/.claude-b@x.example/notes")" = mine ]
    [ ! -e "${HOME}/.claude-b@x.example-2" ]
}

@test "--add keeps nothing when the browser signed in someone else" {
    account "${HOME}/.claude" me@work.example
    STUB_EMAIL=other@x.example run "$SCRIPT" --add b@x.example
    [ "$status" -eq 1 ]
    [[ ${output} == *"the browser signed in 'other@x.example', not b@x.example; nothing was kept"* ]]
    [[ ${output} == *"Sign out of other@x.example in the browser, or use a private window"* ]]
    [ -z "$(compgen -G "${HOME}/.claude-*" || true)" ]
    [ -z "$(compgen -G "${XDG_STATE_HOME}/claude-as/adding.*" || true)" ]
}

@test "--add keeps nothing when the sign-in does not finish" {
    account "${HOME}/.claude" me@work.example
    STUB_LOGIN_FAIL=1 run "$SCRIPT" --add b@x.example
    [ "$status" -eq 1 ]
    [[ ${output} == *"sign-in did not finish; nothing was kept"* ]]
    [ -z "$(compgen -G "${HOME}/.claude-*" || true)" ]
    [ -z "$(compgen -G "${XDG_STATE_HOME}/claude-as/adding.*" || true)" ]
}

@test "three failed sign-ins and a good one leave one home, named after the email" {
    account "${HOME}/.claude" me@work.example
    STUB_EMAIL=me@work.example run "$SCRIPT" --add b@x.example
    STUB_LOGIN_FAIL=1 run "$SCRIPT" --add b@x.example
    STUB_EMAIL=other@x.example run "$SCRIPT" --add b@x.example
    run "$SCRIPT" --add b@x.example
    [ "$status" -eq 0 ]
    run "$SCRIPT"
    [ "$(grep -c 'claude-b@x.example' <<<"${output}")" -eq 1 ]
    [[ ${output} == *"b@x.example"*"~/.claude-b@x.example"$'\n'* || ${output} == *"b@x.example"*"~/.claude-b@x.example" ]]
}

@test "--add warns about a free plan" {
    account "${HOME}/.claude" me@work.example
    STUB_TYPE=claude_free run "$SCRIPT" --add c@x.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"c@x.example has no paid plan"* ]]
}

@test "--add for an email already here signs in another of its organizations" {
    account "${HOME}/.claude" me@x.example claude_team Acme
    STUB_ORG=Personal run "$SCRIPT" --add me@x.example
    [ "$status" -eq 0 ]
    [ -f "${HOME}/.claude-me@x.example/.claude.json" ]
    # Its name tells it apart from the email's other organization.
    [[ ${output} == *"Ready: claude-as me@x.example/pro"* ]]
    STUB_ORG=Third run "$SCRIPT" --add me@x.example
    [ -f "${HOME}/.claude-me@x.example-third/.claude.json" ]
}

@test "--add for an account and organization already here keeps nothing new" {
    account "${HOME}/.claude" me@x.example claude_team Acme
    STUB_ORG=Acme STUB_TYPE=claude_team run "$SCRIPT" --add me@x.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"~/.claude is this account and organization already; nothing new was kept"* ]]
    [ -z "$(compgen -G "${HOME}/.claude-*" || true)" ]
}

@test "--add moves the login it made with the home: the credentials file" {
    account "${HOME}/.claude" me@work.example
    run "$SCRIPT" --add b@x.example
    [ "$status" -eq 0 ]
    [ "$(cat "${HOME}/.claude-b@x.example/.credentials.json")" = '{"token": "for b@x.example"}' ]
    [ "$(file_mode "${HOME}/.claude-b@x.example")" = 700 ]
}

@test "--add on macOS moves the Keychain login, never through a command line" {
    account "${HOME}/.claude" me@work.example
    stub_security
    stub_bin claude <<'EOF'
home=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
if [[ $1 == auth && $2 == login ]]; then
    jq --arg e "$4" '.oauthAccount = {emailAddress: $e, organizationType: "claude_pro", organizationName: "Org", organizationUuid: "Org-id"}' \
        "$home/.claude.json" >"$home/j" && mv "$home/j" "$home/.claude.json"
    svc="Claude Code-credentials-$(printf '%s' "$home" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -c1-8)"
    mkdir -p "$HOME/keychain"
    printf '%s' '{"t":"s3cr\"et"}' >"$HOME/keychain/$svc"
    exit 0
fi
if [[ $1 == auth && $2 == status ]]; then
    svc="Claude Code-credentials-$(printf '%s' "$home" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -c1-8)"
    [[ -f $HOME/keychain/$svc ]] && echo '{"loggedIn": true}' || echo '{"loggedIn": false}'
    exit 0
fi
EOF
    run "$SCRIPT" --add b@x.example
    [ "$status" -eq 0 ]
    local h="${HOME}/.claude-b@x.example"
    [ "$(cat "${HOME}/keychain/$(service_of "${h}")")" = '{"t":"s3cr\"et"}' ]
    [ "$(find "${HOME}/keychain" -type f | wc -l | tr -d ' ')" -eq 1 ]
    ! grep -q 's3cr' "${HOME}/security.argv" || false
    grep -q 's3cr' "${HOME}/security.stdin"
}

@test "--add refuses what is not an email" {
    account "${HOME}/.claude" me@work.example
    run "$SCRIPT" --add 'not-an-email'
    [ "$status" -eq 2 ]
    run "$SCRIPT" --add '../../etc@x.example'
    [ "$status" -eq 2 ]
    [ ! -e "${HOME}/logins" ]
}

@test "--relink adds what is missing and leaves anything else alone" {
    two_accounts
    mkdir -p "${HOME}/.claude/agents" "${HOME}/.claude-home/skills.d"
    rm "${HOME}/.claude-home/skills"
    mkdir "${HOME}/.claude-home/skills"
    run "$SCRIPT" --relink
    [ "$status" -eq 0 ]
    [ "$(readlink "${HOME}/.claude-home/agents")" = "${HOME}/.claude/agents" ]
    [[ ${output} == *"left alone  ~/.claude-home/skills"* ]]
    [ -d "${HOME}/.claude-home/skills" ] && [ ! -L "${HOME}/.claude-home/skills" ]
    run "$SCRIPT" --relink
    [[ ${output} != *linked* ]]
}

@test "--check passes when every home is signed in and sees the history" {
    two_accounts
    run "$SCRIPT" --check
    [ "$status" -eq 0 ]
    [ "$(grep -c 'ok    sees the shared session history' <<<"${output}")" -eq 2 ]
    [ "$(grep -c 'ok    signed in' <<<"${output}")" -eq 2 ]
    # The canary session is gone again: the history holds only real sessions.
    [ -z "$(find "${HOME}/.claude/projects" -name '*.jsonl')" ]
    [ ! -e "${XDG_STATE_HOME}/claude-as/canary" ]
}

@test "--check probes each home outside the herdr pane it runs in" {
    two_accounts
    HERDR_ENV=1 HERDR_PANE_ID=w1:p3 HERDR_TAB_ID=w1:t3 HERDR_WORKSPACE_ID=w1 \
        HERDR_SOCKET_PATH="${HOME}/herdr.sock" run "$SCRIPT" --check
    [ "$status" -eq 0 ]
    [ "$(grep -c '^probe pane=$' "${HOME}/probes")" -eq 2 ]
}

@test "a session claude-as starts keeps its herdr pane" {
    two_accounts
    HERDR_ENV=1 HERDR_PANE_ID=w1:p3 run "$SCRIPT" me@home.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"PANE env=1 pane=w1:p3"* ]]
}

@test "--check fails a home with its own history, a missing link or no login" {
    two_accounts
    rm "${HOME}/.claude-home/projects"
    mkdir "${HOME}/.claude-home/projects"
    touch "${HOME}/.claude-home/.signed-out"
    run "$SCRIPT" --check
    [ "$status" -eq 1 ]
    [[ ${output} == *"FAIL  cannot see the shared session history"* ]]
    [[ ${output} == *"FAIL  projects is the home's own"* ]]
    [[ ${output} == *"FAIL  not signed in"* ]]
    [[ ${output} == *"3 problem(s)"* ]]
}

@test "CLAUDE_AS_HOMES limits the accounts to the homes it names" {
    two_accounts
    CLAUDE_AS_HOMES="${HOME}/.claude-home/" run "$SCRIPT"
    [[ ${output} == *"me@home.example"* ]]
    [[ ${output} != *"me@work.example"* ]]
}

@test "--help prints the usage" {
    run "$SCRIPT" --help
    [ "$status" -eq 0 ]
    [[ ${output} == *"claude-as <email> [claude args]"* ]]
    [[ ${output} != *"set -euo"* ]]
}

@test "setup.sh installs claude-as into ~/.local/bin" {
    grep -q 'ln -sf "${REPO_DIR}/bin/claude-as" "${bin_dir}/claude-as"' \
        "$BATS_TEST_DIRNAME/../setup.sh"
}

@test "a home from an old release keeps its account in .config.json" {
    account "${HOME}/.claude" me@work.example
    mkdir -p "${HOME}/.claude-old"
    jq -n '{oauthAccount: {emailAddress: "old@x.example", organizationType: "claude_max"}}' \
        >"${HOME}/.claude-old/.config.json"
    run "$SCRIPT"
    [[ ${output} == *"old@x.example"*"max"*"~/.claude-old"* ]]
}

@test "--check on macOS fails a Claude Code too old for a login per home" {
    two_accounts
    stub_bin uname 'echo Darwin'
    STUB_VERSION=2.1.143 run "$SCRIPT" --check
    [ "$status" -eq 1 ]
    [[ ${output} == *"Claude Code 2.1.143 keeps one Keychain login for every home"* ]]
    STUB_VERSION=2.1.296 run "$SCRIPT" --check
    [ "$status" -eq 0 ]
}

@test "one account signed in to two homes runs from the shared one" {
    account "${HOME}/.claude" me@x.example claude_team Acme
    linked_home "${HOME}/.claude-copy" me@x.example claude_team Acme
    run "$SCRIPT" me@x.example -p hi
    [ "$status" -eq 0 ]
    [[ ${output} == *"one account in 2 homes; using ~/.claude"* ]]
    [[ ${output} == *"RAN set= home= args=--dangerously-skip-permissions -p hi"* ]]
}

@test "a home's path names it directly" {
    account "${HOME}/.claude" me@x.example claude_team Acme
    linked_home "${HOME}/.claude-copy" me@x.example claude_team Acme
    run "$SCRIPT" '~/.claude-copy' -p hi
    [[ ${output} == *"home=${HOME}/.claude-copy args=--dangerously-skip-permissions -p hi"* ]]
    run "$SCRIPT" "${HOME}/.claude-copy/" -p hi
    [[ ${output} == *"home=${HOME}/.claude-copy args=--dangerously-skip-permissions -p hi"* ]]
    run "$SCRIPT" "${HOME}/.claude" -p hi
    [[ ${output} == *"RAN set= home= args=--dangerously-skip-permissions -p hi"* ]]
    run "$SCRIPT" '~/.nope' -p hi
    [ "$status" -eq 1 ]
    [[ ${output} == *"is not a home"* ]]
}

# --- the account a session last ran as -------------------------------------

SID=3f2a9c1e-7b4d-4e8a-9c6f-1a2b3c4d5e6f

# ran <id> <home>: session-account.sh's record of a start in <home>.
ran() {
    mkdir -p "${XDG_STATE_HOME}/claude-as"
    printf '%s\t%s\t%s\n' "$1" "$2" 1792000000 >>"${XDG_STATE_HOME}/claude-as/sessions"
}

@test "-r <id> with no account resumes as the account the session last ran as" {
    two_accounts
    ran "${SID}" "${HOME}/.claude"
    ran "${SID}" "${HOME}/.claude-home"
    run "$SCRIPT" -r "${SID}"
    [ "$status" -eq 0 ]
    [[ ${output} == *"as its account: me@home.example"* ]]
    [[ ${output} == *"home=${HOME}/.claude-home args=--dangerously-skip-permissions -r ${SID}"* ]]
    run "$SCRIPT" -a --resume="${SID}"
    [[ ${output} == *"home=${HOME}/.claude-home args=--dangerously-skip-permissions --resume=${SID}"* ]]
}

@test "the record outranks CLAUDE_AS for a resume; CLAUDE_AS still starts new sessions" {
    two_accounts
    ran "${SID}" "${HOME}/.claude"
    CLAUDE_AS=me@home.example run "$SCRIPT" --resume "${SID}"
    [[ ${output} == *"RAN set= home= args=--dangerously-skip-permissions --resume ${SID}"* ]]
    CLAUDE_AS=me@home.example run "$SCRIPT" -p hi
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
}

@test "a session name ending in the id's first 8 characters finds its account" {
    two_accounts
    ran "${SID}" "${HOME}/.claude-home"
    run "$SCRIPT" --resume "claude-20260101T0900Z-btree-page-splits-3f2a9c1e"
    [[ ${output} == *"home=${HOME}/.claude-home"* ]]
    # Two recorded ids with that start name no one session.
    ran 3f2a9c1e-0000-4000-8000-000000000000 "${HOME}/.claude"
    run "$SCRIPT" --resume "claude-x-3f2a9c1e"
    [ "$status" -eq 2 ]
    [[ ${output} == *"name the account first"* ]]
}

@test "with no record, the newest prompt in each home's own history decides" {
    two_accounts
    rm -f "${HOME}/.claude-home/history.jsonl"
    printf '{"display":"a","timestamp":1792000000000,"sessionId":"%s"}\n' "${SID}" >"${HOME}/.claude/history.jsonl"
    printf '{"display":"b","timestamp":1792000500000,"sessionId":"%s"}\n' "${SID}" >"${HOME}/.claude-home/history.jsonl"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"home=${HOME}/.claude-home"* ]]
    printf '{"display":"c","timestamp":1792000900000,"sessionId":"%s"}\n' "${SID}" >>"${HOME}/.claude/history.jsonl"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"RAN set= home="* ]]
}

@test "an unknown session, or a record naming a home that is gone, still needs an account" {
    two_accounts
    run "$SCRIPT" -r "${SID}"
    [ "$status" -eq 2 ]
    [[ ${output} == *"name the account first"* ]]
    ran "${SID}" "${HOME}/.claude-gone"
    run "$SCRIPT" -r "${SID}"
    [ "$status" -eq 2 ]
}

@test "naming another account than the session last ran as says so, and continues without a terminal" {
    two_accounts
    ran "${SID}" "${HOME}/.claude"
    run "$SCRIPT" me@home.example -r "${SID}"
    [ "$status" -eq 0 ]
    [[ ${output} == *"session ${SID} runs as me@work.example"* ]]
    [[ ${output} == *"continuing it as me@home.example"* ]]
    [[ ${output} == *"home=${HOME}/.claude-home"* ]]
    run "$SCRIPT" me@work.example -r "${SID}"
    [[ ${output} != *"runs as"* ]]
}

# Answers <reply> to claude-as on a terminal. BSD script(1), as on macOS,
# sends piped input before the prompt and then an EOF, so the reply waits.
on_terminal() {
    if script --version 2>/dev/null | grep -q util-linux; then
        printf '%s\n' "$1" | script -qec "\"$SCRIPT\" me@home.example -r ${SID}" /dev/null
    else
        (sleep 1 && printf '%s\n' "$1") | script -q /dev/null "$SCRIPT" me@home.example -r "${SID}"
    fi
}

@test "on a terminal, a switch of account asks first: no keeps it, yes switches" {
    script -q /dev/null true >/dev/null 2>&1 || script --version 2>/dev/null | grep -q util-linux \
        || skip "needs script(1) for a terminal"
    two_accounts
    ran "${SID}" "${HOME}/.claude"
    run on_terminal n
    [[ ${output} == *"Continue it as me@home.example? [y/N]"* ]]
    [[ ${output} == *"not resumed; as before: claude-as me@work.example -r ${SID}"* ]]
    [[ ${output} != *"RAN "* ]]
    run on_terminal y
    [[ ${output} == *"RAN set=1 home=${HOME}/.claude-home"* ]]
}

@test "one account in two homes is not a switch" {
    account "${HOME}/.claude" me@work.example claude_team Acme
    linked_home "${HOME}/.claude-two" me@work.example claude_team Acme
    ran "${SID}" "${HOME}/.claude-two"
    run "$SCRIPT" me@work.example -r "${SID}"
    [[ ${output} != *"runs as"* ]]
}

@test "--where names a home only for a session that last ran outside ~/.claude" {
    two_accounts
    run "$SCRIPT" --where --resume "${SID}"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    ran "${SID}" "${HOME}/.claude"
    run "$SCRIPT" --where --allow-dangerously-skip-permissions --resume "${SID}"
    [ -z "$output" ]
    ran "${SID}" "${HOME}/.claude-home"
    run "$SCRIPT" --where -r "${SID}"
    [ "$output" = "${HOME}/.claude-home" ]
    run "$SCRIPT" --where -p hi
    [ -z "$output" ]
    run "$SCRIPT" --where --resume
    [ -z "$output" ]
}

# --- the login that owns a session ------------------------------------------

# login <home> <account id>: gives <home>'s login the account id Claude Code
# records (account() already gives its organization "<org>-id").
login() {
    local file="$1/.claude.json"
    [[ $1 == "${HOME}/.claude" ]] && file="${HOME}/.claude.json"
    jq --arg a "$2" '.oauthAccount.accountUuid = $a' "${file}" >"${file}.tmp" && mv "${file}.tmp" "${file}"
}

# ids <home>: that home's login as the record and the transcript hold it.
ids() {
    local file="$1/.claude.json"
    [[ $1 == "${HOME}/.claude" ]] && file="${HOME}/.claude.json"
    jq -r '.oauthAccount | "\(.accountUuid)\t\(.organizationUuid)"' "${file}"
}

# owned <id> <account id> <org id>: a transcript in the shared history whose
# session-owner entry names that login, as Claude Code 2.1.333 writes it.
owned() {
    mkdir -p "${HOME}/.claude/projects/-w"
    printf '{"type":"session-owner","accountUuid":"%s","organizationUuid":"%s","via":"login","sessionId":"%s"}\n' \
        "$2" "$3" "$1" >>"${HOME}/.claude/projects/-w/$1.jsonl"
}

# ran_ids <id> <home> <ids>: session-account.sh's record of a start, with ids.
ran_ids() {
    mkdir -p "${XDG_STATE_HOME}/claude-as"
    printf '%s\t%s\t%s\t%s\tstart\n' "$1" "$2" 1792000000 "$3" >>"${XDG_STATE_HOME}/claude-as/sessions"
}

owned_accounts() {
    two_accounts
    login "${HOME}/.claude" acct-work
    login "${HOME}/.claude-home" acct-home
}

@test "a resume runs as the login that owns the session, over a newer start elsewhere" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    ran "${SID}" "${HOME}/.claude-home"
    run "$SCRIPT" -r "${SID}"
    [ "$status" -eq 0 ]
    [[ ${output} == *"as its account: me@work.example"* ]]
    [[ ${output} == *"RAN set= home= args=--dangerously-skip-permissions -r ${SID}"* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
}

@test "a home whose login changed under its name does not carry its sessions with it" {
    # As on a machine where a /login inside ~/.claude-me@work.example made it
    # me@home.example's: its old record names the path, the owner the login.
    account "${HOME}/.claude" me@work.example claude_team Acme
    login "${HOME}/.claude" acct-work
    linked_home "${HOME}/.claude-me@work.example" me@home.example claude_max Personal
    login "${HOME}/.claude-me@work.example" acct-home
    owned "${SID}" acct-work Acme-id
    ran "${SID}" "${HOME}/.claude-me@work.example"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"RAN set= home= args="* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
    run "$SCRIPT" --where -r "${SID}"
    [ -z "$output" ]
}

@test "with no owner in the transcript, a start's ids decide, not its path" {
    owned_accounts
    ran_ids "${SID}" "${HOME}/.claude" "$(ids "${HOME}/.claude-home")"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
    # A login no home holds any more is not guessed from the path.
    ran_ids "${SID}" "${HOME}/.claude-home" $'acct-gone\tGone-id'
    run "$SCRIPT" -r "${SID}"
    [ "$status" -eq 2 ]
    [[ ${output} == *"name the account first"* ]]
}

@test "an owner whose login is not on this machine falls back to the record" {
    owned_accounts
    owned "${SID}" acct-elsewhere Else-id
    ran "${SID}" "${HOME}/.claude-home"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
}

@test "an answered move to another account than the owner continues past Claude Code's question and records it" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example -r "${SID}"
    [ "$status" -eq 0 ]
    [[ ${output} == *"session ${SID} runs as me@work.example"* ]]
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
    [[ ${output} == *"DIALOG=1"* ]]
    [ "$(tail -n 1 "${XDG_STATE_HOME}/claude-as/sessions" | cut -f1,2,4,5,6)" = "${SID}"$'\t'"${HOME}/.claude-home"$'\t'"$(ids "${HOME}/.claude-home")"$'\t'chosen ]
}

@test "a session moved by name stays there on a bare resume, until moved back" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example -r "${SID}"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
    [[ ${output} == *"DIALOG=1"* ]]
    [[ ${output} == *"session ${SID} stays with me@home.example, where you moved it; claude-as me@work.example -r ${SID} moves it back"* ]]
    # A start from before the ids cannot say where it ran, and changes nothing.
    ran "${SID}" "${HOME}/.claude"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@work.example -r "${SID}"
    [[ ${output} == *"RAN set= home= args="* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"RAN set= home= args="* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
}

@test "a choice whose login left this machine gives way to the owner" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    mkdir -p "${XDG_STATE_HOME}/claude-as"
    printf '%s\t%s\t1792000000\tacct-gone\tGone-id\tchosen\n' "${SID}" "${HOME}/.claude-home" \
        >>"${XDG_STATE_HOME}/claude-as/sessions"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"RAN set= home= args="* ]]
}

@test "a session with no owner moves by name without touching Claude Code's question" {
    owned_accounts
    ran "${SID}" "${HOME}/.claude"
    # Answered, so only the missing owner keeps the switch off.
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example -r "${SID}"
    [[ ${output} == *"continuing it as me@home.example"* ]]
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
}

@test "a new session records no choice and sets nothing" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    run "$SCRIPT" me@home.example -p hi
    [[ ${output} == *"DIALOG=unset"* ]]
    [ ! -e "${XDG_STATE_HOME}/claude-as/sessions" ]
}

@test "on a terminal, answering no records nothing" {
    script -q /dev/null true >/dev/null 2>&1 || script --version 2>/dev/null | grep -q util-linux \
        || skip "needs script(1) for a terminal"
    owned_accounts
    owned "${SID}" acct-work Acme-id
    run on_terminal n
    [[ ${output} == *"not resumed; as before: claude-as me@work.example -r ${SID}"* ]]
    [ ! -e "${XDG_STATE_HOME}/claude-as/sessions" ]
    run on_terminal y
    [[ ${output} == *"DIALOG=1"* ]]
    grep -q $'\tchosen$' "${XDG_STATE_HOME}/claude-as/sessions"
}

@test "--moved answers only for a session moved by name off its owner" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    run "$SCRIPT" --moved --resume "${SID}"
    [ "$status" -eq 1 ]
    # Off its owner, but never moved there by name: Claude Code should ask.
    CLAUDE_CONFIG_DIR="${HOME}/.claude-home" run "$SCRIPT" --moved --resume "${SID}"
    [ "$status" -eq 1 ]
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example -r "${SID}"
    run "$SCRIPT" --moved --resume "${SID}"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    run "$SCRIPT" --moved -a -r "${SID}"
    [ "$status" -eq 0 ]
    run "$SCRIPT" --where --resume "${SID}"
    [ "$output" = "${HOME}/.claude-home" ]
    # Run where its owner is, there is nothing to answer.
    CLAUDE_CONFIG_DIR="${HOME}/.claude" run "$SCRIPT" --moved --resume "${SID}"
    [ "$status" -eq 1 ]
    CLAUDE_CONFIG_DIR="${HOME}/.claude-home/" run "$SCRIPT" --moved --resume "${SID}"
    [ "$status" -eq 0 ]
    run "$SCRIPT" --moved -p hi
    [ "$status" -eq 1 ]
    # A third login was never chosen: the choice names the login, not any move.
    linked_home "${HOME}/.claude-third" me@third.example claude_max Third
    login "${HOME}/.claude-third" acct-third
    CLAUDE_CONFIG_DIR="${HOME}/.claude-third" run "$SCRIPT" --moved --resume "${SID}"
    [ "$status" -eq 1 ]
}

@test "the owner is read from the transcript's end, and from its start past 4 MB of other lines" {
    owned_accounts
    owned "${SID}" acct-home Personal-id
    head -c 4200000 /dev/zero | tr '\0' 'x' >>"${HOME}/.claude/projects/-w/${SID}.jsonl"
    printf '\n' >>"${HOME}/.claude/projects/-w/${SID}.jsonl"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
    owned "${SID}" acct-work Acme-id
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"RAN set= home= args="* ]]
}

@test "a session name ending in the id's first 8 characters finds its owner and records the full id" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    ran "${SID}" "${HOME}/.claude"
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example --resume "claude-20260101T0900Z-btree-page-splits-3f2a9c1e"
    [[ ${output} == *"DIALOG=1"* ]]
    [ "$(tail -n 1 "${XDG_STATE_HOME}/claude-as/sessions" | cut -f1,6)" = "${SID}"$'\t'chosen ]
}

@test "one login in two homes owns its sessions from the shared one" {
    account "${HOME}/.claude" me@work.example claude_team Acme
    login "${HOME}/.claude" acct-work
    linked_home "${HOME}/.claude-two" me@work.example claude_team Acme
    login "${HOME}/.claude-two" acct-work
    owned "${SID}" acct-work Acme-id
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"RAN set= home= args="* ]]
    run "$SCRIPT" me@work.example -r "${SID}"
    [[ ${output} != *"runs as"* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
}

@test "a launch in a home named after another login says so; chosen and organization names do not" {
    account "${HOME}/.claude" me@work.example claude_team Acme
    linked_home "${HOME}/.claude-me@work.example" me@home.example claude_max Personal
    run "$SCRIPT" me@home.example -p hi
    [[ ${output} == *"warning: ~/.claude-me@work.example is signed in as me@home.example"*"claude-as --tidy renames it"* ]]
    rm -rf "${HOME}/.claude-me@work.example"
    linked_home "${HOME}/.claude-Me@Home.example-personal" me@home.example claude_max Personal
    run "$SCRIPT" me@home.example -p hi
    [[ ${output} != *"warning:"* ]]
    rm -rf "${HOME}/.claude-Me@Home.example-personal"
    linked_home "${HOME}/.claude-work" me@home.example claude_max Personal
    run "$SCRIPT" me@home.example -p hi
    [[ ${output} != *"warning:"* ]]
    run "$SCRIPT" me@work.example -p hi
    [[ ${output} != *"warning:"* ]]
}

@test "--check fails Claude Code 2.1.333 to 2.1.336, which cannot be told a move was answered" {
    two_accounts
    STUB_VERSION=2.1.335 run "$SCRIPT" --check
    [[ ${output} == *"FAIL  Claude Code 2.1.335 stops a session moved to another account"*"2.1.337 or later"* ]]
    STUB_VERSION=2.1.336 run "$SCRIPT" --check
    [[ ${output} == *"FAIL  Claude Code 2.1.336 stops a session moved"* ]]
    STUB_VERSION=2.1.337 run "$SCRIPT" --check
    [[ ${output} != *"stops a session moved"* ]]
    STUB_VERSION=2.1.332 run "$SCRIPT" --check
    [[ ${output} != *"stops a session moved"* ]]
}

@test "--move resumes a pane by name, which answers Claude Code's question for it" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    # The command --move types into a pane: a named, confirmed resume.
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example -a --resume "${SID}"
    [[ ${output} == *"continuing it as me@home.example"* ]]
    [[ ${output} == *"DIALOG=1"* ]]
    [[ ${output} == *"CONFIRMED=unset"* ]]
}

@test "without a terminal, a move continues this once: nothing recorded, Claude Code still asks" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    run "$SCRIPT" me@home.example -r "${SID}"
    [[ ${output} == *"continuing it as me@home.example without asking: there is no terminal to ask at, nothing is recorded, and Claude Code may ask"* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
    [ ! -e "${XDG_STATE_HOME}/claude-as/sessions" ]
    # Back to its owner after a move: nothing to ask, the move no longer holds.
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example -r "${SID}"
    run "$SCRIPT" me@work.example -r "${SID}"
    [[ ${output} == *"continuing it as me@work.example without asking: there is no terminal to ask at, and an earlier move of it no longer holds"* ]]
}

@test "the switch is never inherited: each launch decides it" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1 run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"RAN set= home= args="* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
    # Off its owner with no choice for it, as a plain claude left it.
    ran_ids "${SID}" "${HOME}/.claude-home" "$(ids "${HOME}/.claude-home")"
    CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1 run "$SCRIPT" '~/.claude-home' -r "${SID}"
    [[ ${output} == *"DIALOG=unset"* ]]
    CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1 run "$SCRIPT" me@home.example -p hi
    [[ ${output} == *"DIALOG=unset"* ]]
}

@test "a fork as another account records no choice: the original stays where it was" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example -r "${SID}" --fork-session
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
    [ ! -e "${XDG_STATE_HOME}/claude-as/sessions" ]
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"RAN set= home= args="* ]]
}

@test "a later start as another login takes a choice back; one as the chosen login keeps it" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example -r "${SID}"
    ran_ids "${SID}" "${HOME}/.claude-home" "$(ids "${HOME}/.claude-home")"
    run "$SCRIPT" --where -r "${SID}"
    [ "$output" = "${HOME}/.claude-home" ]
    # A plain claude in the owner's home ran it there afterwards.
    ran_ids "${SID}" "${HOME}/.claude" "$(ids "${HOME}/.claude")"
    run "$SCRIPT" --where -r "${SID}"
    [ -z "$output" ]
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"RAN set= home= args="* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
}

@test "a kept choice is written again as it is used, so the record's trim keeps it" {
    owned_accounts
    owned "${SID}" acct-work Acme-id
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example -r "${SID}"
    run "$SCRIPT" -r "${SID}"
    [ "$(grep -c $'\tchosen$' "${XDG_STATE_HOME}/claude-as/sessions")" -eq 2 ]
}

@test "on a terminal, a move off an owner not signed in here asks, naming no command to go back" {
    script -q /dev/null true >/dev/null 2>&1 || script --version 2>/dev/null | grep -q util-linux \
        || skip "needs script(1) for a terminal"
    owned_accounts
    owned "${SID}" acct-elsewhere Else-id
    ran_ids "${SID}" "${HOME}/.claude-home" "$(ids "${HOME}/.claude-home")"
    run on_terminal n
    [[ ${output} == *"session ${SID} runs as an account not signed in here"* ]]
    [[ ${output} == *"Continue it as me@home.example? [y/N]"* ]]
    [[ ${output} == *"not resumed"* && ${output} != *"as before:"* ]]
    run on_terminal y
    [[ ${output} == *"DIALOG=1"* ]]
}

@test "a misnamed home named by its path warns first and moves nothing without an answer" {
    account "${HOME}/.claude" me@work.example claude_team Acme
    login "${HOME}/.claude" acct-work
    linked_home "${HOME}/.claude-me@work.example" me@home.example claude_max Personal
    login "${HOME}/.claude-me@work.example" acct-home
    owned "${SID}" acct-work Acme-id
    run "$SCRIPT" '~/.claude-me@work.example' -r "${SID}"
    [[ ${output} == "claude-as: warning: ~/.claude-me@work.example is signed in as me@home.example"* ]]
    [ "$(grep -c 'warning:' <<<"${output}")" -eq 1 ]
    [[ ${output} == *"session ${SID} runs as me@work.example"* ]]
    [[ ${output} == *"DIALOG=unset"* ]]
    [ ! -e "${XDG_STATE_HOME}/claude-as/sessions" ]
}

@test "an owner entry cut at the window's start, or quoted inside another entry, is not the owner" {
    owned_accounts
    local f="${HOME}/.claude/projects/-w/${SID}.jsonl" tail_part filler
    owned "${SID}" acct-home Personal-id
    # The window (the last 4000000 bytes) starts inside the only later entry.
    tail_part='"type":"session-owner","accountUuid":"acct-work","organizationUuid":"Acme-id"}'
    printf '{"pad":"%s",%s\n' "$(head -c 300 /dev/zero | tr '\0' p)" "${tail_part}" >>"${f}"
    filler=$((4000000 - ${#tail_part} - 1 - 6))
    { head -c $((filler - 1)) /dev/zero | tr '\0' x; printf '\n'; } >>"${f}"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
    # A nested one is another entry's content.
    printf '{"type":"user","toolUseResult":{"type":"session-owner","accountUuid":"acct-work","organizationUuid":"Acme-id"}}\n' >>"${f}"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"home=${HOME}/.claude-home args="* ]]
}

@test "started with SIGPIPE ignored, as from herdr or Claude Code, it prints no pipe errors" {
    two_accounts
    ran "${SID}" "${HOME}/.claude"
    run bash -c 'trap "" PIPE; exec "$1" --where --resume "$2"' _ "$SCRIPT" "${SID}"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    ran "${SID}" "${HOME}/.claude-home"
    run bash -c 'trap "" PIPE; exec "$1" --where -r "$2"' _ "$SCRIPT" "${SID}"
    [ "$output" = "${HOME}/.claude-home" ]
}

@test "--continue resumes this folder's newest session as the account it last ran as" {
    two_accounts
    local work="${BATS_TEST_TMPDIR}/my_repo.v2" key old=11111111-2222-4333-8444-555555555555
    mkdir -p "${work}"
    key=$(cd "${work}" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')
    mkdir -p "${HOME}/.claude/projects/${key}/${SID}/subagents"
    touch -t 202601010000 "${HOME}/.claude/projects/${key}/${old}.jsonl"
    touch -t 202601020000 "${HOME}/.claude/projects/${key}/${SID}.jsonl"
    ran "${old}" "${HOME}/.claude"
    ran "${SID}" "${HOME}/.claude-home"
    cd "${work}"
    run "$SCRIPT" -c
    [[ ${output} == *"home=${HOME}/.claude-home args=--dangerously-skip-permissions -c"* ]]
    run "$SCRIPT" --where -a --continue
    [ "$output" = "${HOME}/.claude-home" ]
    # Claude Code encodes the path: dots and underscores become dashes too.
    [[ ${key} == *"-my-repo-v2" ]]
    touch -t 202601030000 "${HOME}/.claude/projects/${key}/${old}.jsonl"
    run "$SCRIPT" --where --continue
    [ -z "$output" ]
}

@test "--continue finds a non-ASCII folder by the cwd its transcripts record" {
    two_accounts
    local work="${BATS_TEST_TMPDIR}/año" cwd key
    mkdir -p "${work}"
    cwd=$(cd "${work}" && pwd -P)
    # Claude Code makes "ñ" one dash, one UTF-16 unit; sed makes it one per byte.
    key="$(printf '%s' "${cwd%/año}" | sed 's/[^A-Za-z0-9]/-/g')-a-o"
    mkdir -p "${HOME}/.claude/projects/${key}"
    printf '{"type":"user","cwd":"%s","sessionId":"%s"}\n' "${cwd}" "${SID}" \
        >"${HOME}/.claude/projects/${key}/${SID}.jsonl"
    ran "${SID}" "${HOME}/.claude-home"
    cd "${work}"
    run "$SCRIPT" --where --continue
    [ "$output" = "${HOME}/.claude-home" ]
}

@test "--continue in a folder with no session needs an account, as before" {
    two_accounts
    cd "${BATS_TEST_TMPDIR}"
    run "$SCRIPT" -c
    [ "$status" -eq 2 ]
    run "$SCRIPT" --where -c
    [ -z "$output" ]
}

# --- Remote Control keeps a resumed session's own name ----------------------

# titled <id> <title>...: a transcript whose custom titles are, in order, these.
titled() {
    local id=$1 t
    shift
    mkdir -p "${HOME}/.claude/projects/-work"
    for t in "$@"; do
        jq -nc --arg t "${t}" --arg id "${id}" '{type: "custom-title", customTitle: $t, sessionId: $id}'
    done >>"${HOME}/.claude/projects/-work/${id}.jsonl"
}

rc_on() { jq -n "{remoteControlAtStartup: ${1:-true}}" >"${HOME}/.claude/settings.json"; }

@test "--rc-name gives a resumed session's newest title, only when Remote Control starts on its own" {
    two_accounts
    titled "${SID}" claude-dev-20261018T0100Z-first-3f2a9c1e claude-dev-20261018T0100Z-renamed-3f2a9c1e
    run "$SCRIPT" --rc-name --resume "${SID}"
    [ -z "$output" ]
    rc_on false
    run "$SCRIPT" --rc-name --resume "${SID}"
    [ -z "$output" ]
    rc_on
    run "$SCRIPT" --rc-name --resume "${SID}"
    [ "$output" = "claude-dev-20261018T0100Z-renamed-3f2a9c1e" ]
    run "$SCRIPT" --rc-name -r "${SID}" --name mine
    [ "$output" = "mine" ]
    run "$SCRIPT" --rc-name "--resume=${SID}" --name=also-mine
    [ "$output" = "also-mine" ]
}

@test "--rc-name stays out of a print run, a fork, a Remote Control choice, a new session and an unknown one" {
    two_accounts
    rc_on
    titled "${SID}" claude-dev-20261018T0100Z-x-3f2a9c1e
    for args in "-p --resume ${SID}" "--print --resume ${SID}" "--resume ${SID} --fork-session" \
        "--resume ${SID} --remote-control" "--resume ${SID} --remote-control=other" \
        "--resume" "-p hi" "" "--resume 00000000-0000-4000-8000-000000000000"; do
        # shellcheck disable=SC2086
        run "$SCRIPT" --rc-name ${args}
        [ -z "$output" ] || { echo "args: ${args} -> ${output}"; false; }
    done
}

@test "--rc-name leaves a title out that would read as an option, and a project that turns Remote Control off" {
    two_accounts
    rc_on
    titled "${SID}" -looks-like-an-option
    run "$SCRIPT" --rc-name --resume "${SID}"
    [ -z "$output" ]
    titled "${SID}" fine-name
    mkdir -p "${HOME}/repo/.claude"
    echo '{"remoteControlAtStartup": false}' >"${HOME}/repo/.claude/settings.local.json"
    run bash -c 'cd "$1" && "$2" --rc-name --resume "$3"' _ "${HOME}/repo" "$SCRIPT" "${SID}"
    [ -z "$output" ]
    run "$SCRIPT" --rc-name --resume "${SID}"
    [ "$output" = "fine-name" ]
}

@test "--rc-name finds the session a hook name or --continue resumes" {
    two_accounts
    rc_on
    ran "${SID}" "${HOME}/.claude-home"
    titled "${SID}" claude-lap-20261018T0100Z-btree-3f2a9c1e
    run "$SCRIPT" --rc-name --resume claude-lap-20261018T0100Z-btree-3f2a9c1e
    [ "$output" = "claude-lap-20261018T0100Z-btree-3f2a9c1e" ]
    mkdir -p "${HOME}/work"
    mv "${HOME}/.claude/projects/-work" "${HOME}/.claude/projects/$(printf '%s' "$(cd "${HOME}/work" && pwd -P)" | sed 's/[^A-Za-z0-9]/-/g')"
    run bash -c 'cd "$1" && "$2" --rc-name -c' _ "${HOME}/work" "$SCRIPT"
    [ "$output" = "claude-lap-20261018T0100Z-btree-3f2a9c1e" ]
}

@test "a resume through claude-as, also to another account, passes the name in front of the arguments" {
    two_accounts
    rc_on
    ran "${SID}" "${HOME}/.claude"
    titled "${SID}" claude-dev-20261018T0100Z-x-3f2a9c1e
    run "$SCRIPT" -r "${SID}" -- hi
    [[ ${output} == *"args=--dangerously-skip-permissions --remote-control claude-dev-20261018T0100Z-x-3f2a9c1e -r ${SID} -- hi"* ]]
    run "$SCRIPT" me@home.example -a --resume "${SID}"
    [[ ${output} == *"home=${HOME}/.claude-home args=--dangerously-skip-permissions --remote-control claude-dev-20261018T0100Z-x-3f2a9c1e --resume ${SID}"* ]]
    run "$SCRIPT" me@home.example -p hi
    [[ ${output} == *"args=--dangerously-skip-permissions -p hi"* ]]
}

@test "a launch names Remote Control's made-up names after the machine, unless the prefix is set" {
    two_accounts
    printf 'host_alias=dev\n' >"${HOME}/.claude/statusline.local.conf"
    run "$SCRIPT" me@work.example -p hi
    [[ ${output} == *"RC prefix=claude-dev"* ]]
    CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX=mine run "$SCRIPT" me@work.example -p hi
    [[ ${output} == *"RC prefix=mine"* ]]
    CLAUDE_HOST_ALIAS=off run "$SCRIPT" me@work.example -p hi
    [[ ${output} == *"RC prefix=unset"* ]]
}

@test "--host-alias reads the machine's short name as the session-name hook does" {
    local hook="$BATS_TEST_DIRNAME/../.claude/hooks/session-name.sh" title from_hook
    mkdir -p "${HOME}/.claude/statusline.d"
    check() {
        title=$(jq -nc '{hook_event_name: "UserPromptSubmit", session_id: "0ed0b890-9116-4571-8ae6-17a3d0013f8c"}' \
            | CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_SESSION_NAME_TOPIC=off bash "${hook}" | jq -r .hookSpecificOutput.sessionTitle)
        # One expression per -e: BSD sed reads "t; s/.*//" as a label.
        from_hook=$(sed -E -e 's/^claude-(.*)-[0-9]{4}T[0-9]{4}-0ed0b890$/\1/' -e t -e 's/.*//' <<<"${title}")
        [ "$("$SCRIPT" --host-alias)" = "${from_hook}" ] || { echo "hook=${title} claude-as=$("$SCRIPT" --host-alias)"; false; }
    }
    HOSTNAME=devbox-dev-01 check
    HOSTNAME=Laptop-Dev-01.local check
    printf 'host_alias=wrong\n' >"${HOME}/.claude/statusline.conf"
    printf '# x\nhost_alias = lap\n' >"${HOME}/.claude/statusline.d/workstation.conf"
    check
    [ "$("$SCRIPT" --host-alias)" = "lap" ]
    printf 'host_alias=lab01\n' >"${HOME}/.claude/statusline.local.conf"
    check
    CLAUDE_HOST_ALIAS="A Very Long Machine Name" check
    [ -z "$(CLAUDE_HOST_ALIAS=off "$SCRIPT" --host-alias)" ]
}

@test "--rc-name reads the newest copy of a transcript a moved folder left twice, and its end first" {
    two_accounts
    rc_on
    titled "${SID}" from-the-old-folder
    mkdir -p "${HOME}/.claude/projects/-zz-moved"
    touch -t 202601010000 "${HOME}/.claude/projects/-work/${SID}.jsonl"
    {
        jq -nc --arg id "${SID}" '{type: "custom-title", customTitle: "early", sessionId: $id}'
        # Past the 4 MB the end is read from: the title is found again in full.
        head -c 4200000 /dev/zero | tr '\0' 'x'
        echo
    } >"${HOME}/.claude/projects/-zz-moved/${SID}.jsonl"
    run "$SCRIPT" --rc-name --resume "${SID}"
    [ "$output" = "early" ]
    jq -nc --arg id "${SID}" '{type: "custom-title", customTitle: "latest", sessionId: $id}' \
        >>"${HOME}/.claude/projects/-zz-moved/${SID}.jsonl"
    run "$SCRIPT" --rc-name --resume "${SID}"
    [ "$output" = "latest" ]
}

# --- --move: every session in herdr to one account --------------------------

# The stub herdr keeps one line per pane in $HOME/panes:
# <pane>\t<status>\t<session id or empty>\t<claude argv, or "-" for none>\t<pid>
# where <pid> is a real process standing in for that claude.
# /exit through the agent ends it and empties the session, as Claude Code does,
# unless $HOME/dialog-<pane> stands for a dialog herdr refuses to type into.
# /exit also copies the run's recovery file to $HOME/at-exit. `pane run` runs
# the command as the pane's shell would, its output in $HOME/pane-out, then
# brings the --resume id back idle and records the start in $STUB_MOVED_HOME,
# as session-account.sh does. Every call is logged.
stub_herdr() {
    stub_bin herdr <<'EOF'
state=$HOME/panes
echo "herdr $*" >>"$HOME/herdr.log"
row() { awk -F'\t' -v p="$1" '$1 == p' "$state"; }
set_row() { awk -F'\t' -v OFS='\t' -v p="$1" -v s="$2" -v i="$3" '$1 == p {$2 = s; $3 = i} 1' "$state" >"$state.t" && mv "$state.t" "$state"; }
case "$1 $2" in
"agent list")
    awk -F'\t' '$3 != ""' "$state" | jq -R -s '{result: {agents: [split("\n")[] | select(. != "") | split("\t")
        | {pane_id: .[0], agent: "claude", agent_status: .[1], agent_session: {value: .[2]}}]}}' ;;
"pane get")
    row "$3" | jq -R -s '{result: {pane: (split("\n")[0] | split("\t")
        | if .[2] == "" then {pane_id: .[0]} else {pane_id: .[0], agent: "claude", agent_status: .[1], agent_session: {value: .[2]}} end)}}' ;;
"pane process-info")
    row "$4" | jq -R -s '{result: {process_info: {foreground_processes: [split("\n")[0] | split("\t")
        | select(.[2] != "" and .[3] != "-") | {pid: (.[4] | tonumber), argv: (.[3] | split(" "))}]}}}' ;;
"agent prompt")
    [ -e "$HOME/dialog-$3" ] && exit 1
    # herdr timing out after delivering the prompt.
    if [ -e "$HOME/late-$3" ]; then
        kill "$(row "$3" | cut -f5)" 2>/dev/null
        set_row "$3" "" ""
        exit 1
    fi
    cat "$XDG_STATE_HOME"/claude-as/*.resume >"$HOME/at-exit" 2>/dev/null
    if [ "$4" = /exit ]; then
        kill "$(row "$3" | cut -f5)" 2>/dev/null
        set_row "$3" "" ""
    fi ;;
"pane run")
    (env -u CLAUDE_AS_MOVE_DETACHED bash -c "$4") >>"$HOME/pane-out" 2>&1 </dev/null
    id=$(printf '%s' "${*:4}" | grep -oE -- '--resume [^ ]+' | cut -d' ' -f2)
    if [ -n "$id" ]; then
        set_row "$3" idle "$id"
        printf '%s\t%s\t%s\n' "$id" "$STUB_MOVED_HOME" 1792009999 >>"$XDG_STATE_HOME/claude-as/sessions"
    fi ;;
esac
exit 0
EOF
}

# pane <pane> <status> <session id> [claude argv | -]: a pane whose claude is
# a process of its own, recorded under ~/.claude/sessions as Claude Code does,
# with a transcript to resume unless the test wrote one.
pane() {
    # Off bats' own descriptors, or bats would wait for it to end.
    sleep 600 </dev/null >/dev/null 2>&1 3>&- &
    echo "$!" >>"${HOME}/pids"
    printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "${4:-claude --allow-dangerously-skip-permissions --resume $3}" "$!" >>"${HOME}/panes"
    mkdir -p "${HOME}/.claude/sessions"
    printf '{"pid":%s,"sessionId":"%s"}\n' "$!" "$3" >"${HOME}/.claude/sessions/$!.json"
    [[ -e ${HOME}/.claude/projects/-p/$3.jsonl ]] || transcript "$3" '{"type":"user"}'
}

teardown() {
    [[ -s ${HOME}/pids ]] || return 0
    xargs kill <"${HOME}/pids" 2>/dev/null || true
}

# transcript <id> <json line>...: the session's transcript, one record a line.
transcript() {
    local id=$1
    shift
    mkdir -p "${HOME}/.claude/projects/-p"
    printf '%s\n' "$@" >"${HOME}/.claude/projects/-p/${id}.jsonl"
}

move_setup() {
    two_accounts
    stub_herdr
    : >"${HOME}/panes"
    mkdir -p "${XDG_STATE_HOME}/claude-as"
    export STUB_MOVED_HOME="${HOME}/.claude-home"
    # The command a pane runs names this very script.
    ME="'$(cd "$(dirname "$SCRIPT")" && pwd -P)/claude-as'"
    # No Bash tool jobs unless a test says so.
    stub_bin pgrep 'exit 1'
}

@test "--move resumes each Claude session in herdr as the account, by this script's own path" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}"
    run "$SCRIPT" --move me@home.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"w1:p1: ${SID} moved to me@home.example"* ]]
    grep -q "herdr agent prompt w1:p1 /exit" "${HOME}/herdr.log"
    grep -qF "herdr pane run w1:p1 CLAUDE_AS_CONFIRMED=${SID} ${ME} me@home.example --resume ${SID}" "${HOME}/herdr.log"
    grep -q "RAN set=1 home=${HOME}/.claude-home args=--dangerously-skip-permissions --resume ${SID}" "${HOME}/pane-out"
    # How to finish it is written down before /exit, and dropped once it runs.
    grep -qF "w1:p1	${SID}	CLAUDE_AS_CONFIRMED=${SID} ${ME} me@home.example --resume ${SID}" "${HOME}/at-exit"
    ! compgen -G "${XDG_STATE_HOME}/claude-as/*.resume" || false
}

@test "--move keeps bypass on with other flags, as claude reads it, and leaves a launcher's --settings behind" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}" "claude --settings /s/menu/1.json --model opus --dangerously-skip-permissions --mcp-config /m.json --resume ${SID}"
    run "$SCRIPT" --move me@home.example
    [ "$status" -eq 0 ]
    grep -qF "${ME} me@home.example -a --model='opus' --resume ${SID}" "${HOME}/herdr.log"
    # What claude itself receives: the bypass flag, never a bare -a.
    grep -q "args=--dangerously-skip-permissions --model=opus --resume ${SID}$" "${HOME}/pane-out"
    ! grep -q -- " -a \|--settings\|--mcp-config" "${HOME}/pane-out" || false
    # A mode the session switched to since goes first as well.
    : >"${HOME}/panes" && : >"${HOME}/pane-out"
    pane w1:p1 idle "${SID}" "claude --model opus --resume ${SID}"
    transcript "${SID}" '{"permissionMode":"bypassPermissions"}'
    ran "${SID}" "${HOME}/.claude"
    run "$SCRIPT" --move me@home.example
    grep -q "args=--dangerously-skip-permissions --model=opus --resume ${SID}$" "${HOME}/pane-out"
}

@test "--move takes a model with brackets whole, as both fish and claude read it" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}" "claude --model claude-opus-5-5[1m] --resume ${SID}"
    run "$SCRIPT" --move me@home.example
    grep -qF "${ME} me@home.example --model='claude-opus-5-5[1m]' --resume ${SID}" "${HOME}/herdr.log"
    grep -qF "args=--dangerously-skip-permissions --model=claude-opus-5-5[1m] --resume ${SID}" "${HOME}/pane-out"
    if command -v fish >/dev/null 2>&1; then
        fish --no-execute -c "$(grep -oE "CLAUDE_AS_CONFIRMED=.*" "${HOME}/herdr.log")"
    fi
}

@test "--move trusts the session claude's own process records over herdr's" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}"
    local pid
    pid=$(cut -f5 "${HOME}/panes")
    mkdir -p "${HOME}/.claude/sessions"
    # A `claude -p` from the pane's Bash tool left herdr naming its session.
    printf '{"pid":%s,"sessionId":"4c3b2a1d-0000-4000-8000-000000000001"}\n' "${pid}" >"${HOME}/.claude/sessions/${pid}.json"
    run "$SCRIPT" --move me@home.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"left alone: herdr names session ${SID}, but its claude (pid ${pid}) runs 4c3b2a1d-0000-4000-8000-000000000001"* ]]
    ! grep -q "agent prompt" "${HOME}/herdr.log" || false
    # When they agree, it moves.
    printf '{"pid":%s,"sessionId":"%s"}\n' "${pid}" "${SID}" >"${HOME}/.claude/sessions/${pid}.json"
    run "$SCRIPT" --move me@home.example
    [[ ${output} == *"w1:p1: ${SID} moved to me@home.example"* ]]
}

@test "--move leaves a session whose claude keeps no process record alone, unless --force" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}"
    rm "${HOME}"/.claude/sessions/*.json
    run "$SCRIPT" --move me@home.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"keeps no record of its session to check herdr against"* ]]
    ! grep -q "agent prompt" "${HOME}/herdr.log" || false
    run "$SCRIPT" --move me@home.example --pane w1:p1 --force
    [[ ${output} == *"w1:p1: ${SID} moved to me@home.example"* ]]
}

@test "--move resumes a session that exited although herdr reported /exit failed" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}"
    touch "${HOME}/late-w1:p1"
    run "$SCRIPT" --move me@home.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"w1:p1: ${SID} moved to me@home.example"* ]]
}

@test "--move leaves a session with no transcript to resume alone" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}"
    rm "${HOME}/.claude/projects/-p/${SID}.jsonl"
    run "$SCRIPT" --move me@home.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"${SID} left alone: it has no transcript to resume"* ]]
    ! grep -q "agent prompt" "${HOME}/herdr.log" || false
}

@test "--move leaves a session already on that account alone" {
    move_setup
    ran "${SID}" "${HOME}/.claude-home"
    pane w1:p1 idle "${SID}"
    run "$SCRIPT" --move me@home.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"already runs as me@home.example"* ]]
    ! grep -q "agent prompt" "${HOME}/herdr.log" || false
}

@test "--move --dry-run says what it would run and touches nothing" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}"
    run "$SCRIPT" --move me@home.example --dry-run
    [ "$status" -eq 0 ]
    [[ ${output} == *"w1:p1: would move ${SID} from me@work.example to me@home.example"* ]]
    [[ ${output} == *"by running: CLAUDE_AS_CONFIRMED=${SID} ${ME} me@home.example --resume ${SID}"* ]]
    ! grep -q "agent prompt\|pane run" "${HOME}/herdr.log" || false
}

@test "--move resumes in the permission mode the session is in now, not the one it started in" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}"
    transcript "${SID}" '{"cwd":"/","permissionMode":"default"}' '{"permissionMode":"bypassPermissions"}'
    run "$SCRIPT" --move me@home.example --dry-run
    [[ ${output} == *"me@home.example -a --resume ${SID}"* ]]
    transcript "${SID}" '{"permissionMode":"acceptEdits"}'
    run "$SCRIPT" --move me@home.example --dry-run
    [[ ${output} == *"me@home.example --permission-mode='acceptEdits' --resume ${SID}"* ]]
    # Launched in bypass, switched back to the default since: named, as the
    # launch would otherwise start it in bypass again.
    : >"${HOME}/panes"
    pane w1:p1 idle "${SID}" "claude --dangerously-skip-permissions --model opus --resume ${SID}"
    transcript "${SID}" '{"permissionMode":"default"}'
    run "$SCRIPT" --move me@home.example --dry-run
    [[ ${output} == *"me@home.example --permission-mode='default' --model='opus' --resume ${SID}"* ]]
    # No mode recorded: the launch flag stands.
    transcript "${SID}" '{"cwd":"/"}'
    run "$SCRIPT" --move me@home.example --dry-run
    [[ ${output} == *"me@home.example -a --model='opus' --resume ${SID}"* ]]
}

@test "--move resumes in the folder the session was launched in" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    mkdir -p "${HOME}/work tree/sub"
    pane w1:p1 idle "${SID}"
    transcript "${SID}" "{\"cwd\":\"${HOME}/work tree\"}" "{\"cwd\":\"${HOME}/work tree/sub\"}"
    run "$SCRIPT" --move me@home.example
    grep -qF "herdr pane run w1:p1 cd '${HOME}/work tree' && CLAUDE_AS_CONFIRMED=${SID}" "${HOME}/herdr.log"
}

@test "--move never puts a folder a shell would read differently into the command" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    mkdir -p "${HOME}/a\\b"
    pane w1:p1 idle "${SID}"
    transcript "${SID}" "{\"cwd\":\"${HOME}/a\\\\b\"}"
    run "$SCRIPT" --move me@home.example --dry-run
    [[ ${output} == *"cannot resume from ${HOME}/a\\b; using the pane's folder"* ]]
    [[ ${output} == *"by running: CLAUDE_AS_CONFIRMED="* ]]
}

@test "--move leaves a session whose Bash tool runs jobs alone, unless --force names its pane" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}"
    stub_bin pgrep 'case "$2" in 7001) echo 7002 ;; 7002) exit 1 ;; *) echo 7001 ;; esac'
    stub_bin ps 'case "$4" in 7001) echo "bash -c source /h/.claude/shell-snapshots/snapshot-bash-1.sh" ;; 7002) echo "ng serve --port 4200" ;; esac'
    run "$SCRIPT" --move me@home.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"left alone: its Bash tool runs jobs that would end with it"* ]]
    [[ ${output} == *"ng serve --port 4200"* ]]
    ! grep -q "agent prompt" "${HOME}/herdr.log" || false
    run "$SCRIPT" --move me@home.example --pane w1:p1 --force
    [[ ${output} == *"w1:p1: ${SID} moved to me@home.example"* ]]
}

@test "--move leaves a session whose claude process herdr cannot show alone, unless --force" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}" -
    run "$SCRIPT" --move me@home.example
    [[ ${output} == *"herdr shows no claude process, so its jobs cannot be checked"* ]]
    ! grep -q "agent prompt" "${HOME}/herdr.log" || false
    run "$SCRIPT" --move me@home.example --pane w1:p1 --force
    [[ ${output} == *"moved to me@home.example"* ]]
}

@test "--move leaves a session still busy after --wait alone, and fails" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 working "${SID}"
    run "$SCRIPT" --move me@home.example --wait 0
    [ "$status" -eq 1 ]
    [[ ${output} == *"still busy after 0 s, or gone; left alone"* ]]
    [[ ${output} == *"1 session(s) not moved"* ]]
    ! grep -q "agent prompt" "${HOME}/herdr.log" || false
}

@test "--move stopped while it waits for a busy agent stops at once and moves no other" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    ran 4c3b2a1d-0000-4000-8000-000000000001 "${HOME}/.claude"
    pane w1:p1 working "${SID}"
    pane w1:p2 working 4c3b2a1d-0000-4000-8000-000000000001
    "$SCRIPT" --move me@home.example --wait 300 >"${HOME}/out" 2>&1 &
    local pid=$! i
    sleep 2
    kill -TERM "${pid}"
    for ((i = 0; i < 20; i++)); do
        kill -0 "${pid}" 2>/dev/null || break
        sleep 0.5
    done
    ! kill -0 "${pid}" 2>/dev/null || false
    grep -q "w1:p1: ${SID} left alone: stopping" "${HOME}/out"
    grep -q "stopped; the sessions after w1:p1 were not moved" "${HOME}/out"
    ! grep -q "w1:p2" "${HOME}/out" || false
    ! grep -q "agent prompt" "${HOME}/herdr.log" || false
}

@test "--move leaves an agent at a dialog as it was" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}"
    touch "${HOME}/dialog-w1:p1"
    run "$SCRIPT" --move me@home.example
    [ "$status" -eq 1 ]
    [[ ${output} == *"did not take /exit (a dialog open?); left as it was"* ]]
    ! grep -q "pane run" "${HOME}/herdr.log" || false
    # It never exited, so there is nothing to resume.
    ! compgen -G "${XDG_STATE_HOME}/claude-as/*.resume" || false
    [[ ${output} != *"exited and not resumed"* ]]
}

@test "--move reports a session that came back under another account" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    pane w1:p1 idle "${SID}"
    STUB_MOVED_HOME="${HOME}/.claude" run "$SCRIPT" --move me@home.example
    [ "$status" -eq 1 ]
    [[ ${output} == *"came back, but its record says me@work.example, not me@home.example"* ]]
}

@test "--move checks where the session started, not the choice its own resume recorded" {
    move_setup
    login "${HOME}/.claude" acct-work
    login "${HOME}/.claude-home" acct-home
    owned "${SID}" acct-work Acme-id
    ran_ids "${SID}" "${HOME}/.claude" "$(ids "${HOME}/.claude")"
    pane w1:p1 idle "${SID}"
    STUB_MOVED_HOME="${HOME}/.claude" run "$SCRIPT" --move me@home.example
    [ "$status" -eq 1 ]
    grep -q $'\tchosen$' "${XDG_STATE_HOME}/claude-as/sessions"
    [[ ${output} == *"came back, but its record says me@work.example, not me@home.example"* ]]
}

@test "--move moves a session running elsewhere than an older choice for it" {
    move_setup
    login "${HOME}/.claude" acct-work
    login "${HOME}/.claude-home" acct-home
    owned "${SID}" acct-work Acme-id
    printf '%s\t%s\t1792000000\tacct-home\tPersonal-id\tchosen\n' "${SID}" "${HOME}/.claude-home" \
        >>"${XDG_STATE_HOME}/claude-as/sessions"
    # It started since in the owner's home: it runs there, whatever was chosen.
    printf '%s\t%s\t1792000001\n' "${SID}" "${HOME}/.claude" >>"${XDG_STATE_HOME}/claude-as/sessions"
    pane w1:p1 idle "${SID}"
    run "$SCRIPT" --move me@home.example --dry-run
    [[ ${output} != *"already runs as"* ]]
}

@test "--move started from an agent's pane runs on detached and moves that pane last" {
    move_setup
    ran "${SID}" "${HOME}/.claude"
    ran 4c3b2a1d-0000-4000-8000-000000000001 "${HOME}/.claude"
    pane w1:p2 idle 4c3b2a1d-0000-4000-8000-000000000001
    pane w1:p1 idle "${SID}"
    HERDR_ENV=1 HERDR_PANE_ID=w1:p2 run "$SCRIPT" --move me@home.example
    [ "$status" -eq 0 ]
    [[ ${output} == *"moving in the background, this pane last"* ]]
    [[ ${output} == *"stop it between sessions with: kill "* ]]
    local log i
    for ((i = 0; i < 40; i++)); do
        log=$(ls "${XDG_STATE_HOME}"/claude-as/move-2*.log 2>/dev/null | head -1)
        [[ -n ${log} ]] && grep -q "w1:p2: .* moved to" "${log}" && break
        sleep 0.5
    done
    grep -q "w1:p1: ${SID} moved to me@home.example" "${log}"
    grep -q "w1:p2: 4c3b2a1d-0000-4000-8000-000000000001 moved to me@home.example" "${log}"
    # The calling pane last, after every other.
    [ "$(grep -n 'moved to' "${log}" | tail -1 | grep -c w1:p2)" -eq 1 ]
}

@test "a confirmation from --move answers for its session only, and never reaches claude" {
    two_accounts
    ran "${SID}" "${HOME}/.claude"
    CLAUDE_AS_CONFIRMED="${SID}" run "$SCRIPT" me@home.example -r "${SID}"
    [[ ${output} == *"continuing it as me@home.example"* ]]
    [[ ${output} == *"CONFIRMED=unset"* ]]
}

@test "--move needs herdr, an account and known options" {
    two_accounts
    run "$SCRIPT" --move
    [ "$status" -eq 2 ]
    run "$SCRIPT" --move me@home.example --bogus
    [ "$status" -eq 2 ]
    [[ ${output} == *"unknown option --bogus"* ]]
    PATH="${STUB_DIR}:/usr/bin:/bin" run "$SCRIPT" --move me@home.example
    [[ ${output} == *"needs herdr"* ]]
}

# The machine this was found on: a home named for one account that the browser
# signed in as another, a second retry of it, the account itself on a third
# retry, and a fourth whose sign-in was left unfinished.
four_retries() {
    account "${HOME}/.claude" me@home.example claude_max Personal
    linked_home "${HOME}/.claude-me@work.example" me@home.example claude_max Personal
    touch "${HOME}/.claude-me@work.example/.signed-out"
    linked_home "${HOME}/.claude-me@work.example-2" me@home.example claude_max Personal
    linked_home "${HOME}/.claude-me@work.example-3" me@work.example claude_team Acme
    echo '{"token": "work"}' >"${HOME}/.claude-me@work.example-3/.credentials.json"
    mkdir -p "${HOME}/.claude-me@work.example-4"
    echo '{"hasCompletedOnboarding": true}' >"${HOME}/.claude-me@work.example-4/.claude.json"
}

@test "--tidy turns four retries into one home per account, each named after it" {
    four_retries
    echo 'kept prompt' >"${HOME}/.claude-me@work.example-2/history.jsonl"
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} == *"archived    ~/.claude-me@work.example -> "*"(not signed in)"* ]]
    [[ ${output} == *"archived    ~/.claude-me@work.example-2 -> "*"(the same account and organization as ~/.claude)"* ]]
    [[ ${output} == *"archived    ~/.claude-me@work.example-4 -> "*"(not signed in)"* ]]
    [[ ${output} == *"renamed     ~/.claude-me@work.example-3 -> ~/.claude-me@work.example"* ]]
    run "$SCRIPT"
    [ "$(grep -c '@' <<<"${output}")" -eq 2 ]
    [[ ${output} == *"me@home.example"*"~/.claude"$'\n'* ]]
    [[ ${output} == *"me@work.example"*"~/.claude-me@work.example" || ${output} == *"me@work.example"*"~/.claude-me@work.example"$'\n'* ]]
    [ "$(cat "${HOME}/.claude-me@work.example/.credentials.json")" = '{"token": "work"}' ]
    run "$SCRIPT" me@work.example -p hi
    [[ ${output} == *"home=${HOME}/.claude-me@work.example args="* ]]
}

@test "--tidy archives keep the history and drop the credentials" {
    four_retries
    echo 'kept prompt' >"${HOME}/.claude-me@work.example-2/history.jsonl"
    echo '{"token": "dup"}' >"${HOME}/.claude-me@work.example-2/.credentials.json"
    run "$SCRIPT" --tidy
    local archived
    archived=$(compgen -G "${XDG_STATE_HOME}/claude-as/removed/.claude-me@work.example-2-*")
    [ "$(cat "${archived}/history.jsonl")" = 'kept prompt' ]
    [ ! -e "${archived}/.credentials.json" ]
    [ "$(file_mode "${XDG_STATE_HOME}/claude-as/removed")" = 700 ]
    # Its links point into the shared home and still do: nothing shared was moved.
    [ "$(readlink "${archived}/projects")" = "${HOME}/.claude/projects" ]
    [ -d "${HOME}/.claude/projects" ]
}

@test "--tidy --dry-run changes nothing and shows the whole plan" {
    four_retries
    run "$SCRIPT" --tidy --dry-run
    [ "$status" -eq 0 ]
    [[ ${output} == *"would archive ~/.claude-me@work.example (not signed in)"* ]]
    [[ ${output} == *"would archive ~/.claude-me@work.example-2 (the same account and organization as ~/.claude)"* ]]
    [[ ${output} == *"would archive ~/.claude-me@work.example-4 (not signed in)"* ]]
    # The name an archive would free counts as free.
    [[ ${output} == *"would rename ~/.claude-me@work.example-3 -> ~/.claude-me@work.example"* ]]
    [ -d "${HOME}/.claude-me@work.example-4" ] && [ -d "${HOME}/.claude-me@work.example-3" ]
    [ ! -e "${XDG_STATE_HOME}/claude-as/removed" ]
}

@test "--tidy a second time has nothing to do" {
    four_retries
    run "$SCRIPT" --tidy
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [ "$output" = "nothing to tidy: one home per account, each named after it" ]
}

@test "--tidy never touches the shared home, signed in or not" {
    account "${HOME}/.claude" me@home.example
    touch "${HOME}/.claude/.signed-out"
    linked_home "${HOME}/.claude-me@work.example" me@work.example claude_team Acme
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [ -f "${HOME}/.claude.json" ] && [ -d "${HOME}/.claude" ]
    [[ ${output} == "nothing to tidy"* ]]
}

@test "--tidy keeps a name the user chose" {
    account "${HOME}/.claude" me@home.example
    linked_home "${HOME}/.claude-work" me@work.example claude_team Acme
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [ -f "${HOME}/.claude-work/.claude.json" ]
    [[ ${output} == "nothing to tidy"* ]]
}

@test "--tidy renames a home named after another email to its own" {
    account "${HOME}/.claude" me@home.example
    linked_home "${HOME}/.claude-someone@else.example" me@work.example claude_team Acme
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [ -f "${HOME}/.claude-me@work.example/.claude.json" ]
    [ ! -e "${HOME}/.claude-someone@else.example" ]
}

@test "--tidy names a second organization of one email after the organization" {
    account "${HOME}/.claude" me@home.example
    linked_home "${HOME}/.claude-me@work.example" me@work.example claude_team Acme
    linked_home "${HOME}/.claude-me@work.example-2" me@work.example claude_pro "Side Gig"
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [ -f "${HOME}/.claude-me@work.example/.claude.json" ]
    [ -f "${HOME}/.claude-me@work.example-side-gig/.claude.json" ]
    run "$SCRIPT" --tidy
    [[ ${output} == "nothing to tidy"* ]]
}

@test "--tidy leaves alone a home a running session uses, when it would archive it" {
    four_retries
    STUB_LIVE="${HOME}/.claude-me@work.example-4" run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} == *"left alone  ~/.claude-me@work.example-4: not signed in, but it is in use by claude (101); run --tidy once it ends"* ]]
    [ -d "${HOME}/.claude-me@work.example-4" ]
}

@test "--tidy renames a home in use and leaves a link the running sessions follow" {
    four_retries
    local old="${HOME}/.claude-me@work.example-3" new="${HOME}/.claude-me@work.example"
    mkdir -p "${XDG_STATE_HOME}/claude-as"
    printf 'aaaaaaaa-0000-4000-8000-000000000001\t%s\t1\n' "${old}" >"${XDG_STATE_HOME}/claude-as/sessions"
    STUB_LIVE="${old}" run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} == *"renamed     ~/.claude-me@work.example-3 -> ~/.claude-me@work.example (running sessions use it through a link)"* ]]
    [ "$(readlink "${old}")" = "${new}" ]
    [ "$(cat "${old}/.credentials.json")" = '{"token": "work"}' ]
    grep -qx "aaaaaaaa-0000-4000-8000-000000000001	${new}	1" "${XDG_STATE_HOME}/claude-as/sessions"
    # A link is not a home: the list shows the account once.
    run "$SCRIPT"
    [ "$(grep -c 'me@work.example' <<<"${output}")" -eq 1 ]
}

@test "a later --tidy drops the link once no session uses it" {
    four_retries
    local old="${HOME}/.claude-me@work.example-3"
    STUB_LIVE="${old}" run "$SCRIPT" --tidy
    STUB_LIVE="${old}" run "$SCRIPT" --tidy
    [ -L "${old}" ]
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} == *"dropped     ~/.claude-me@work.example-3: a link no running session uses"* ]]
    [ ! -e "${old}" ] && [ ! -L "${old}" ]
    [ -d "${HOME}/.claude-me@work.example" ]
}

@test "--tidy leaves a link it did not make alone" {
    account "${HOME}/.claude" me@home.example
    mkdir -p "${HOME}/elsewhere"
    ln -s "${HOME}/elsewhere" "${HOME}/.claude-tool"
    run "$SCRIPT" --tidy
    [ -L "${HOME}/.claude-tool" ]
}

@test "--tidy undoes a rename the login does not survive" {
    account "${HOME}/.claude" me@home.example
    linked_home "${HOME}/.claude-me@work.example-3" me@work.example claude_team Acme
    stub_bin claude <<'EOF'
home=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
if [[ $1 == auth && $2 == status ]]; then
    [[ $home == *-3 ]] && echo '{"loggedIn": true}' || echo '{"loggedIn": false}'
    exit 0
fi
EOF
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} == *"left alone  ~/.claude-me@work.example-3: its login did not survive the move to ~/.claude-me@work.example"* ]]
    [ -f "${HOME}/.claude-me@work.example-3/.claude.json" ]
    [ ! -e "${HOME}/.claude-me@work.example" ]
}

@test "--tidy on macOS carries the Keychain login and deletes an archived one" {
    four_retries
    stub_security
    local old="${HOME}/.claude-me@work.example-3" new="${HOME}/.claude-me@work.example"
    mkdir -p "${HOME}/keychain"
    printf 'work-secret' >"${HOME}/keychain/$(service_of "${old}")"
    printf 'dup-secret' >"${HOME}/keychain/$(service_of "${HOME}/.claude-me@work.example-2")"
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [ "$(cat "${HOME}/keychain/$(service_of "${new}")")" = work-secret ]
    [ ! -e "${HOME}/keychain/$(service_of "${old}")" ]
    [ ! -e "${HOME}/keychain/$(service_of "${HOME}/.claude-me@work.example-2")" ]
    ! grep -q secret "${HOME}/security.argv" || false
}

@test "--tidy with the Keychain locked says so and still moves a file login" {
    four_retries
    stub_security
    mkdir -p "${HOME}/keychain"
    printf 'work-secret' >"${HOME}/keychain/$(service_of "${HOME}/.claude-me@work.example-3")"
    STUB_KEYCHAIN_LOCKED=1 run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} == *"the Keychain is locked or refused the copy; ~/.claude-me@work.example-3 keeps its Keychain login"* ]]
    [ "$(cat "${HOME}/.claude-me@work.example/.credentials.json")" = '{"token": "work"}' ]
}

@test "--tidy refuses an option it does not know" {
    account "${HOME}/.claude" me@home.example
    run "$SCRIPT" --tidy --yes
    [ "$status" -eq 2 ]
    [[ ${output} == *"usage: claude-as --tidy [--dry-run]"* ]]
}

@test "--check names a misnamed and a duplicate home, and the command that fixes them" {
    four_retries
    run "$SCRIPT" --check
    [ "$status" -eq 1 ]
    [[ ${output} == *"FAIL  the same account and organization as another home: claude-as --tidy archives it"* ]]
    [[ ${output} == *"FAIL  not named after me@work.example: claude-as --tidy renames it to"* ]]
    [[ ${output} == *"FAIL  not signed in: claude-as --add <email> signs one in, claude-as --tidy archives it"* ]]
}

@test "--check passes once --tidy ran" {
    four_retries
    local h name
    for h in "${HOME}"/.claude-*; do
        for name in hooks skills settings.json projects; do
            [[ -e ${h}/${name} ]] || ln -s "${HOME}/.claude/${name}" "${h}/${name}"
        done
    done
    run "$SCRIPT" --tidy
    run "$SCRIPT" --check
    [ "$status" -eq 0 ]
}

@test "a session that ran in a renamed home resumes in its new place" {
    four_retries
    local id=aaaaaaaa-0000-4000-8000-000000000002 old="${HOME}/.claude-me@work.example-3"
    mkdir -p "${XDG_STATE_HOME}/claude-as" "${HOME}/.claude/projects/-x"
    echo '{}' >"${HOME}/.claude/projects/-x/${id}.jsonl"
    printf '%s\t%s\t1\n' "${id}" "${old}" >"${XDG_STATE_HOME}/claude-as/sessions"
    STUB_LIVE="${old}" run "$SCRIPT" --tidy
    # The running session's hook writes the old path again; it still resolves.
    printf '%s\t%s\t2\n' "${id}" "${old}" >>"${XDG_STATE_HOME}/claude-as/sessions"
    run "$SCRIPT" -r "${id}"
    [ "$status" -eq 0 ]
    [[ ${output} == *"home=${HOME}/.claude-me@work.example args="* ]]
    run "$SCRIPT" --where -r "${id}"
    [ "$output" = "${HOME}/.claude-me@work.example" ]
}

@test "--tidy leaves a home in use alone when its login is in the Keychain" {
    four_retries
    stub_security
    local old="${HOME}/.claude-me@work.example-3"
    mkdir -p "${HOME}/keychain"
    printf 'work-secret' >"${HOME}/keychain/$(service_of "${old}")"
    STUB_LIVE="${old}" run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} == *"left alone  ~/.claude-me@work.example-3: should be ~/.claude-me@work.example, but its Keychain login is in use by claude (101); run --tidy once it ends"* ]]
    [ -d "${old}" ] && [ ! -L "${old}" ]
    [ "$(cat "${HOME}/keychain/$(service_of "${old}")")" = work-secret ]
    # Once it ends, the next --tidy renames it and carries the login.
    run "$SCRIPT" --tidy
    [ "$(cat "${HOME}/keychain/$(service_of "${HOME}/.claude-me@work.example")")" = work-secret ]
}

@test "dropping a link moves session records written through it to the new home" {
    four_retries
    local id=aaaaaaaa-0000-4000-8000-000000000003 old="${HOME}/.claude-me@work.example-3"
    STUB_LIVE="${old}" run "$SCRIPT" --tidy
    mkdir -p "${XDG_STATE_HOME}/claude-as"
    printf '%s\t%s\t5\n' "${id}" "${old}" >>"${XDG_STATE_HOME}/claude-as/sessions"
    run "$SCRIPT" --tidy
    [ ! -L "${old}" ]
    grep -qx "${id}	${HOME}/.claude-me@work.example	5" "${XDG_STATE_HOME}/claude-as/sessions"
}

@test "an archived duplicate's sessions resume in the home of the same account that stays" {
    four_retries
    local id=aaaaaaaa-0000-4000-8000-000000000004
    mkdir -p "${XDG_STATE_HOME}/claude-as"
    printf '%s\t%s\t1\n' "${id}" "${HOME}/.claude-me@work.example-2" >"${XDG_STATE_HOME}/claude-as/sessions"
    run "$SCRIPT" --tidy
    grep -qx "${id}	${HOME}/.claude	1" "${XDG_STATE_HOME}/claude-as/sessions"
}

@test "--add with every name taken says so instead of moving to nowhere" {
    account "${HOME}/.claude" me@work.example
    mkdir -p "${HOME}/.claude-b@x.example" "${HOME}/.claude-b@x.example-org" "${HOME}/.claude-b@x.example-org-id"
    run "$SCRIPT" --add b@x.example
    [ "$status" -eq 1 ]
    [[ ${output} == *"no free name for b@x.example"* ]]
    [ -z "$(compgen -G "${XDG_STATE_HOME}/claude-as/adding.*" || true)" ]
}

@test "a login named with its organization takes the plain name once it is free" {
    account "${HOME}/.claude" me@home.example
    linked_home "${HOME}/.claude-b@x.example" someone@else.example
    touch "${HOME}/.claude-b@x.example/.signed-out"
    run "$SCRIPT" --add b@x.example
    [ -f "${HOME}/.claude-b@x.example-org/.claude.json" ]
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} == *"renamed     ~/.claude-b@x.example-org -> ~/.claude-b@x.example"* ]]
    jq -e '.oauthAccount.emailAddress == "b@x.example"' "${HOME}/.claude-b@x.example/.claude.json"
}

@test "two organizations of one email without org ids are not duplicates" {
    account "${HOME}/.claude" me@home.example
    linked_home "${HOME}/.claude-a@x.example" a@x.example
    linked_home "${HOME}/.claude-a@x.example-2" a@x.example
    local h
    for h in "${HOME}/.claude-a@x.example" "${HOME}/.claude-a@x.example-2"; do
        jq '.oauthAccount.organizationUuid = ""' "${h}/.claude.json" >"${h}/j" && mv "${h}/j" "${h}/.claude.json"
    done
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} != *archived* ]]
    [ -f "${HOME}/.claude-a@x.example/.claude.json" ]
    run "$SCRIPT"
    [ "$(grep -c 'a@x.example' <<<"${output}")" -eq 2 ]
}

@test "--tidy with only held homes left does not claim there is nothing to do" {
    four_retries
    local two="${HOME}/.claude-me@work.example-2"
    STUB_LIVE="${two}:${two}:${two}" run "$SCRIPT" --tidy
    STUB_LIVE="${two}:${two}:${two}" run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} == *"but it is in use by claude (101), claude (102) and 1 more"* ]]
    [[ ${output} != *"nothing to tidy"* ]]
}

# --- Copying a Keychain login, and picking an account ---

# Runs a command on a terminal, so claude-as sees one: util-linux's script(1)
# on Linux, the BSD one on macOS. Input comes from stdin. BSD script types an
# end of file as soon as its input ends, which can reach the terminal before
# the program reads, so its input is held open a little longer.
on_tty() {
    if script --version 2>/dev/null | grep -q util-linux; then
        script -qec "$(printf '%q ' "$@")" /dev/null
    else
        {
            sleep 1
            cat
            sleep 2
        } | script -q /dev/null "$@"
    fi
}

need_tty() {
    command -v script >/dev/null 2>&1 || skip "script(1) gives the picker a terminal"
}

# Three accounts, each signed in once.
three_accounts() {
    account "${HOME}/.claude" me@home.example claude_max Personal
    linked_home "${HOME}/.claude-me@work.example" me@work.example claude_team Acme
    linked_home "${HOME}/.claude-you@other.example" you@other.example claude_pro Other
}

@test "--tidy keeps a home whose Keychain login does not fit on one security -i line" {
    four_retries
    stub_security
    local old="${HOME}/.claude-me@work.example-3" long
    long=$(head -c 5000 /dev/zero | tr '\0' 'k')
    mkdir -p "${HOME}/keychain"
    printf '%s' "${long}" >"${HOME}/keychain/$(service_of "${old}")"
    run "$SCRIPT" --tidy
    [[ ${output} == *"~/.claude-me@work.example-3 keeps its name: its Keychain login does not fit on one security -i line"* ]]
    [ -d "${old}" ]
    [ "$(cat "${HOME}/keychain/$(service_of "${old}")")" = "${long}" ]
    [ ! -e "${HOME}/keychain/$(service_of "${HOME}/.claude-me@work.example")" ]
    [ ! -e "${HOME}/security.stdin" ]
    ! grep -q kkkk "${HOME}/security.argv" || false
}

@test "--tidy copies a login that fits exactly on one security -i line" {
    four_retries
    stub_security
    local old="${HOME}/.claude-me@work.example-3" new="${HOME}/.claude-me@work.example" fit prefix
    prefix="add-generic-password -U -s \"$(service_of "${new}")\" -a \"${USER:-$(id -un)}\" -w \"\""
    fit=$(head -c $((4094 - ${#prefix})) /dev/zero | tr '\0' 'k')
    mkdir -p "${HOME}/keychain"
    printf '%s' "${fit}" >"${HOME}/keychain/$(service_of "${old}")"
    run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [ "$(cat "${HOME}/keychain/$(service_of "${new}")")" = "${fit}" ]
    [ ! -e "${HOME}/keychain/$(service_of "${old}")" ]
}

@test "--tidy keeps a home whose Keychain login holds a line break" {
    four_retries
    stub_security
    local old="${HOME}/.claude-me@work.example-3"
    mkdir -p "${HOME}/keychain"
    printf 'one\ntwo' >"${HOME}/keychain/$(service_of "${old}")"
    run "$SCRIPT" --tidy
    [[ ${output} == *"keeps its name: its Keychain login does not fit on one security -i line"* ]]
    [ -d "${old}" ]
    [ "$(cat "${HOME}/keychain/$(service_of "${old}")")" = $'one\ntwo' ]
}

@test "a copy that does not read back whole is deleted, and the home and its login stay" {
    four_retries
    stub_security
    local old="${HOME}/.claude-me@work.example-3" new="${HOME}/.claude-me@work.example"
    mkdir -p "${HOME}/keychain"
    printf 'work-secret' >"${HOME}/keychain/$(service_of "${old}")"
    STUB_KEYCHAIN_CUT=4 run "$SCRIPT" --tidy
    [[ ${output} == *"~/.claude-me@work.example-3 keeps its name: its Keychain login could not be copied"* ]]
    [[ ${output} != *"did not survive"* ]]
    [ -d "${old}" ] && [ ! -e "${new}" ]
    [ ! -e "${HOME}/keychain/$(service_of "${new}")" ]
    [ "$(cat "${HOME}/keychain/$(service_of "${old}")")" = work-secret ]
}

@test "--tidy over SSH, where the Keychain login exists but cannot be read, renames nothing" {
    four_retries
    stub_security
    local old="${HOME}/.claude-me@work.example-3" new="${HOME}/.claude-me@work.example"
    mkdir -p "${HOME}/keychain"
    printf 'work-secret' >"${HOME}/keychain/$(service_of "${old}")"
    STUB_KEYCHAIN_NO_SECRET=1 run "$SCRIPT" --tidy --dry-run
    [[ ${output} == *"left alone  ~/.claude-me@work.example-3: should be ~/.claude-me@work.example, but its Keychain login cannot be read here"* ]]
    [[ ${output} != *"would rename ~/.claude-me@work.example-3"* ]]
    STUB_KEYCHAIN_NO_SECRET=1 run "$SCRIPT" --tidy
    [ "$status" -eq 0 ]
    [[ ${output} == *"but its Keychain login cannot be read here; run --tidy in a terminal of the desktop session"* ]]
    [ -d "${old}" ] && [ ! -e "${new}" ]
    [ "$(cat "${HOME}/keychain/$(service_of "${old}")")" = work-secret ]
    [ ! -e "${HOME}/security.stdin" ]
}

@test "who holds a home finds it as the last word of a process's environment" {
    four_retries
    local old="${HOME}/.claude-me@work.example-4"
    STUB_PS_LAST=1 STUB_LIVE="${old}" run "$SCRIPT" --tidy --dry-run
    [[ ${output} == *"but it is in use by claude (101); run --tidy once it ends"* ]]
}

@test "a picker named but not installed says so, rather than reading as a cancel" {
    three_accounts
    need_tty
    local bin="${BATS_TEST_TMPDIR}/nopick" p
    mkdir -p "${bin}"
    for c in bash jq sed grep awk cut tr sort head tail cat mkdir dirname basename ps id uname readlink env \
        script sha256sum shasum sleep wc find ls mktemp date stat; do
        # A version manager's shim works only beside its manager: link the
        # first real copy on PATH.
        p=$(type -ap "${c}" | grep -vF '/shims/' | head -n 1 || true)
        if [[ -n ${p} ]]; then
            ln -sf "${p}" "${bin}/${c}"
        elif [[ ${c} == bash || ${c} == jq ]]; then
            skip "${c} is reachable only through a shim"
        fi
    done
    ln -sf "${STUB_DIR}/claude" "${bin}/claude"
    CLAUDE_AS_PICKER=gum PATH="${bin}" run on_tty "$SCRIPT" </dev/null
    [[ ${output} == *"CLAUDE_AS_PICKER is gum, which is not installed"* ]]
    [[ ${output} != *RAN* ]]
}

@test "a bare claude-as with stderr away from the terminal lists instead of asking unseen" {
    three_accounts
    need_tty
    stub_bin gum 'echo picked-anyway'
    run on_tty bash -c "'$SCRIPT' 2>/dev/null" </dev/null
    [[ ${output} == *EMAIL* ]]
    [[ ${output} != *picked-anyway* ]]
}

@test "a rename whose new home does not sign in leaves the old Keychain login as it was" {
    four_retries
    stub_security
    local old="${HOME}/.claude-me@work.example-3" new="${HOME}/.claude-me@work.example"
    mkdir -p "${HOME}/keychain"
    printf 'work-secret' >"${HOME}/keychain/$(service_of "${old}")"
    stub_bin claude <<'EOF'
home=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
if [[ $1 == auth && $2 == status ]]; then
    # Signed in where it always was, never in a home it moved to.
    if [[ $home == *-3 || $home == "$HOME/.claude" ]]; then echo '{"loggedIn": true}'; else echo '{"loggedIn": false}'; fi
    exit 0
fi
[[ $1 == --version ]] && echo "2.1.296 (Claude Code)"
exit 0
EOF
    run "$SCRIPT" --tidy
    [ -d "${old}" ] && [ ! -L "${old}" ]
    [ "$(cat "${HOME}/keychain/$(service_of "${old}")")" = work-secret ]
    [ ! -e "${HOME}/keychain/$(service_of "${new}")" ]
    # The old login was only read, never written.
    ! grep -q "$(service_of "${old}")" "${HOME}/security.stdin" || false
}

@test "who holds a home leaves out a process that ended between the two looks" {
    four_retries
    local old="${HOME}/.claude-me@work.example-4"
    stub_bin ps <<'EOF'
if [[ $1 == -p ]]; then
    # 101 has ended: BSD ps prints nothing for it, procps fails.
    [[ $2 == 101 ]] && { [[ -n ${STUB_PS_FAILS:-} ]] && exit 1; exit 0; }
    echo /opt/bin/claude
    exit 0
fi
IFS=: read -ra live <<<"${STUB_LIVE:-}"
n=100
for h in "${live[@]}"; do
    n=$((n + 1))
    [[ $* == *pid=* ]] && printf '%s ' "$n"
    printf '/usr/bin/claude TERM=xterm CLAUDE_CONFIG_DIR=%s HOME=/h\n' "$h"
done
EOF
    STUB_LIVE="${old}:${old}" run "$SCRIPT" --tidy --dry-run
    [[ ${output} == *"but it is in use by claude (102); run --tidy once it ends"* ]]
    [[ ${output} != *"(101)"* ]]
    STUB_PS_FAILS=1 STUB_LIVE="${old}:${old}" run "$SCRIPT" --tidy --dry-run
    [[ ${output} == *"but it is in use by claude (102); run --tidy once it ends"* ]]
}

@test "a bare claude-as without a terminal lists the accounts, as scripts read it" {
    three_accounts
    run "$SCRIPT" </dev/null
    [ "$status" -eq 0 ]
    [[ ${output} == *EMAIL* && ${output} == *me@work.example* && ${output} == *you@other.example* ]]
    [[ ${output} != *RAN* ]] || { echo "OUT: ${output}" >&3; false; }
}

@test "a bare claude-as with CLAUDE_AS set runs that account without asking" {
    three_accounts
    CLAUDE_AS=you@other.example run "$SCRIPT" </dev/null
    [ "$status" -eq 0 ]
    [[ ${output} == *"home=${HOME}/.claude-you@other.example"* ]]
}

@test "--pick without a terminal refuses instead of waiting" {
    three_accounts
    run "$SCRIPT" --pick </dev/null
    [ "$status" -eq 2 ]
    [[ ${output} == *"--pick needs a terminal"* ]]
    [[ ${output} != *RAN* ]] || { echo "OUT: ${output}" >&3; false; }
}

@test "the picker lists each account once, by the name claude-as takes" {
    four_retries
    need_tty
    stub_bin gum <<'EOF'
shift 4
printf '%s\n' "$@" >"$HOME/picker.rows"
printf '%s\n' "$1"
EOF
    on_tty "$SCRIPT" --pick </dev/null >/dev/null 2>&1 || true
    [ "$(cut -f1 "${HOME}/picker.rows" | sort | uniq -d | wc -l | tr -d ' ')" -eq 0 ]
    grep -q '^me@work.example	team	Acme$' "${HOME}/picker.rows"
    grep -q '^me@home.example	' "${HOME}/picker.rows"
}

@test "the picker runs the account chosen in gum" {
    three_accounts
    need_tty
    stub_bin gum <<'EOF'
for row in "$@"; do [[ $row == you@other.example* ]] && printf '%s\n' "$row"; done
exit 0
EOF
    run on_tty "$SCRIPT" </dev/null
    [ "$status" -eq 0 ]
    [[ ${output} == *"home=${HOME}/.claude-you@other.example"* ]]
}

@test "the picker passes claude's arguments on after --pick" {
    three_accounts
    need_tty
    stub_bin gum <<'EOF'
for row in "$@"; do [[ $row == me@work.example* ]] && printf '%s\n' "$row"; done
exit 0
EOF
    run on_tty "$SCRIPT" --pick --model opus </dev/null
    [ "$status" -eq 0 ]
    [[ ${output} == *"home=${HOME}/.claude-me@work.example"* ]]
    [[ ${output} == *"--model opus"* ]]
}

@test "the picker falls back to fzf without gum" {
    three_accounts
    need_tty
    stub_bin fzf 'grep "^me@work.example"'
    CLAUDE_AS_PICKER=fzf run on_tty "$SCRIPT" </dev/null
    [ "$status" -eq 0 ]
    [[ ${output} == *"home=${HOME}/.claude-me@work.example"* ]]
}

@test "the picker's numbered menu needs nothing installed" {
    three_accounts
    need_tty
    local first want
    CLAUDE_AS_PICKER=menu run on_tty "$SCRIPT" <<<'1'
    [ "$status" -eq 0 ]
    first=$(grep -o '1) [^[:space:]]*' <<<"${output}" | head -n 1 | cut -c4-)
    [ -n "${first}" ]
    case ${first} in
        me@home.example) want="home= " ;;
        *) want="home=${HOME}/.claude-${first} " ;;
    esac
    [[ ${output} == *"${want}"* ]]
}

@test "a cancelled pick runs nothing and says so by its status" {
    three_accounts
    need_tty
    stub_bin gum 'exit 130'
    run on_tty "$SCRIPT" --pick </dev/null
    [[ ${output} != *RAN* ]] || { echo "OUT: ${output}" >&3; false; }
    [ ! -e "${HOME}/logins" ]
}

@test "a bare claude-as whose pick fails runs nothing, not the shared home" {
    three_accounts
    need_tty
    stub_bin gum 'exit 1'
    run on_tty "$SCRIPT" </dev/null
    [[ ${output} != *RAN* ]] || { echo "OUT: ${output}" >&3; false; }
}

@test "CLAUDE_AS_PICKER names only a picker claude-as knows" {
    three_accounts
    need_tty
    CLAUDE_AS_PICKER=dmenu run on_tty "$SCRIPT" </dev/null
    [[ ${output} == *"CLAUDE_AS_PICKER is gum, fzf or menu, not 'dmenu'"* ]]
    [[ ${output} != *RAN* ]] || { echo "OUT: ${output}" >&3; false; }
}

@test "--check notes which account a bare claude runs as" {
    three_accounts
    run "$SCRIPT" --check
    [[ ${output} == *"note  a bare claude runs as me@home.example here; claude-as with no arguments asks which account"* ]]
}

@test "--list lists even at a terminal" {
    three_accounts
    need_tty
    stub_bin gum 'echo picked; exit 1'
    run on_tty "$SCRIPT" --list </dev/null
    [[ ${output} == *EMAIL* ]]
    [[ ${output} != *picked* ]]
}

@test "starting an account links what the shared home gained since, and nothing else" {
    three_accounts
    local h="${HOME}/.claude-me@work.example"
    mkdir -p "${HOME}/.claude/rules" "${h}/agents"
    echo fleet >"${HOME}/.claude/rules/workstation.md"
    mkdir -p "${HOME}/.claude/agents"
    run "$SCRIPT" me@work.example -p hi
    [ "$status" -eq 0 ]
    [ "$(readlink "${h}/rules")" = "${HOME}/.claude/rules" ]
    [ "$(cat "${h}/rules/workstation.md")" = fleet ]
    # A real folder of the account's own stays as it is, and says nothing.
    [ -d "${h}/agents" ] && [ ! -L "${h}/agents" ]
    [[ ${output} != *"left alone"* && ${output} != *linked* ]]
}

@test "two starts racing to make the same link both start" {
    three_accounts
    local h="${HOME}/.claude-me@work.example"
    mkdir -p "${HOME}/.claude/rules"
    # The other start makes the link between this one's look and its ln.
    stub_bin ln <<'EOF'
/bin/ln "$@"
exit 1
EOF
    run "$SCRIPT" --relink
    [ "$status" -eq 0 ]
    [[ ${output} == *"linked      ~/.claude-me@work.example/rules"* ]]
    run "$SCRIPT" me@work.example -p hi
    [ "$status" -eq 0 ]
    [[ ${output} == *RAN* ]]
}

# --- Code Mode: each account's one-time answer, and resumes ------------------

# code_mode [value]: the shared settings turn Code Mode on (or set <value>).
code_mode() {
    jq --arg v "${1:-1}" '.env.CLAUDE_CODE_EXPERIMENTAL_CODE_MODE = $v' "${HOME}/.claude/settings.json" >"${HOME}/cm.json"
    mv "${HOME}/cm.json" "${HOME}/.claude/settings.json"
}

accepted() {
    jq -e '.codeModeCaveatsAcceptedV1 == true and .codeModeAutoModeCaveatAcceptedV1 == true' "$1" >/dev/null
}

# repl_mode <id> <true|false>...: a transcript whose repl-mode entries are, in order, these.
repl_mode() {
    local id=$1 v
    shift
    mkdir -p "${HOME}/.claude/projects/-work"
    for v in "$@"; do
        jq -nc --argjson v "${v}" --arg id "${id}" '{type: "repl-mode", replMode: $v, sessionId: $id}'
    done >>"${HOME}/.claude/projects/-work/${id}.jsonl"
}

@test "--relink records Code Mode's answer once in every home where it is on, keeping the rest" {
    two_accounts
    code_mode
    run "$SCRIPT" --relink
    [ "$status" -eq 0 ]
    [[ ${output} == *"accepted    Code Mode for ~/.claude"$'\n'* ]]
    [[ ${output} == *"accepted    Code Mode for ~/.claude-home"* ]]
    accepted "${HOME}/.claude.json"
    accepted "${HOME}/.claude-home/.claude.json"
    [ "$(jq -r .oauthAccount.emailAddress "${HOME}/.claude-home/.claude.json")" = me@home.example ]
    [ "$(file_mode "${HOME}/.claude-home/.claude.json")" = 600 ]
    run "$SCRIPT" --relink
    [ "$status" -eq 0 ]
    [[ ${output} != *accepted* ]]
    [ -z "$(find "${HOME}" -maxdepth 2 -name '.claude.json.*')" ]
}

@test "--relink records no answer where Code Mode is off, or a 0 keeps it off" {
    two_accounts
    run "$SCRIPT" --relink
    [ "$status" -eq 0 ]
    [[ ${output} != *accepted* ]]
    code_mode 0
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1 run "$SCRIPT" --relink
    [ "$status" -eq 0 ]
    [[ ${output} != *accepted* ]]
    code_mode 1
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=0 run "$SCRIPT" --relink
    [ "$status" -eq 0 ]
    [[ ${output} != *accepted* ]]
    run jq -e 'has("codeModeCaveatsAcceptedV1")' "${HOME}/.claude-home/.claude.json"
    [ "$status" -ne 0 ]
}

@test "Code Mode turned on in the environment alone counts too" {
    two_accounts
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1 run "$SCRIPT" --relink
    [ "$status" -eq 0 ]
    accepted "${HOME}/.claude-home/.claude.json"
}

@test "Code Mode reads true, yes and on as on, and false, no and off as off, as Claude Code does" {
    two_accounts
    code_mode TRUE
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=off run "$SCRIPT" --relink
    [[ ${output} != *accepted* ]]
    code_mode false
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=" yes " run "$SCRIPT" --relink
    [[ ${output} != *accepted* ]]
    jq '.env.CLAUDE_CODE_EXPERIMENTAL_CODE_MODE = false' "${HOME}/.claude/settings.json" >"${HOME}/cm.json"
    mv "${HOME}/cm.json" "${HOME}/.claude/settings.json"
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1 run "$SCRIPT" --relink
    [[ ${output} != *accepted* ]]
    code_mode On
    run "$SCRIPT" --relink
    accepted "${HOME}/.claude-home/.claude.json"
    # Blanks around the word count for nothing, as Claude Code trims them.
    jq 'del(.codeModeCaveatsAcceptedV1, .codeModeAutoModeCaveatAcceptedV1)' \
        "${HOME}/.claude-home/.claude.json" >"${HOME}/a.json"
    mv "${HOME}/a.json" "${HOME}/.claude-home/.claude.json"
    echo '{}' >"${HOME}/.claude/settings.json"
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=" on " run "$SCRIPT" --relink
    [ "$status" -eq 0 ]
    accepted "${HOME}/.claude-home/.claude.json"
}

@test "a linked account file is left to whoever owns it" {
    two_accounts
    code_mode
    mv "${HOME}/.claude-home/.claude.json" "${HOME}/elsewhere.json"
    ln -s "${HOME}/elsewhere.json" "${HOME}/.claude-home/.claude.json"
    run "$SCRIPT" --relink
    [ "$status" -eq 0 ]
    [ -L "${HOME}/.claude-home/.claude.json" ]
    run accepted "${HOME}/elsewhere.json"
    [ "$status" -ne 0 ]
}

@test "a start and --add record the answer before Claude Code runs" {
    two_accounts
    code_mode
    run "$SCRIPT" me@home.example
    [ "$status" -eq 0 ]
    [[ ${output} == *RAN* ]]
    accepted "${HOME}/.claude-home/.claude.json"
    run "$SCRIPT" --add New@Home.example
    [ "$status" -eq 0 ]
    accepted "${HOME}/.claude-new@home.example/.claude.json"
    [ "$(jq -r .oauthAccount.emailAddress "${HOME}/.claude-new@home.example/.claude.json")" = New@Home.example ]
}

@test "a Code Mode session resumes in Code Mode, without Remote Control, once it is off for new ones" {
    two_accounts
    rc_on
    titled "${SID}" claude-dev-20261018T0100Z-x-3f2a9c1e
    repl_mode "${SID}" true
    ran "${SID}" "${HOME}/.claude-home"
    run "$SCRIPT" -r "${SID}"
    [ "$status" -eq 0 ]
    [[ ${output} == *"CODEMODE=1"* ]]
    [[ ${output} != *--remote-control* ]]
    run "$SCRIPT" --rc-name --resume "${SID}"
    [ -z "$output" ]
}

@test "a session that left Code Mode, or never ran in it, keeps Remote Control and the environment" {
    two_accounts
    rc_on
    titled "${SID}" claude-dev-20261018T0100Z-x-3f2a9c1e
    ran "${SID}" "${HOME}/.claude-home"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"--remote-control claude-dev-20261018T0100Z-x-3f2a9c1e"* ]]
    [[ ${output} == *"CODEMODE=unset"* ]]
    repl_mode "${SID}" true false
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"--remote-control claude-dev-20261018T0100Z-x-3f2a9c1e"* ]]
    [[ ${output} == *"CODEMODE=unset"* ]]
}

@test "a 0 kept for a Code Mode session stays, and so does its Remote Control name" {
    two_accounts
    rc_on
    titled "${SID}" claude-dev-20261018T0100Z-x-3f2a9c1e
    repl_mode "${SID}" true
    ran "${SID}" "${HOME}/.claude-home"
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=0 run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"CODEMODE=0"* ]]
    [[ ${output} == *"--remote-control claude-dev-20261018T0100Z-x-3f2a9c1e"* ]]
    jq '.env.CLAUDE_CODE_EXPERIMENTAL_CODE_MODE = "0"' "${HOME}/.claude/settings.json" >"${HOME}/cm.json"
    mv "${HOME}/cm.json" "${HOME}/.claude/settings.json"
    run "$SCRIPT" -r "${SID}"
    [[ ${output} == *"CODEMODE=unset"* ]]
    [[ ${output} == *"--remote-control claude-dev-20261018T0100Z-x-3f2a9c1e"* ]]
    run "$SCRIPT" --rc-name --resume "${SID}"
    [ "$output" = "claude-dev-20261018T0100Z-x-3f2a9c1e" ]
}

# filler <bytes>: that many bytes of transcript lines that are not repl-mode.
filler() { head -c "$1" /dev/zero | tr '\0' 'x' | fold -w 1000 && echo; }

@test "a long transcript is read at its two ends only" {
    two_accounts
    local dir="${HOME}/.claude/projects/-work" id
    mkdir -p "${dir}"
    # An entry at the start, then a long session: found in the first 2 MB.
    id=00000000-0000-4000-8000-0000000000a1
    { jq -nc '{type: "repl-mode", replMode: true}'; filler 5000000; } >"${dir}/${id}.jsonl"
    ran "${id}" "${HOME}/.claude-home"
    run "$SCRIPT" -r "${id}"
    [[ ${output} == *"CODEMODE=1"* ]]
    # Only at the end: found in the last 4 MB.
    id=00000000-0000-4000-8000-0000000000a2
    { filler 5000000; jq -nc '{type: "repl-mode", replMode: true}'; } >"${dir}/${id}.jsonl"
    ran "${id}" "${HOME}/.claude-home"
    run "$SCRIPT" -r "${id}"
    [[ ${output} == *"CODEMODE=1"* ]]
    # Only between the two ends: not read.
    id=00000000-0000-4000-8000-0000000000a3
    { filler 3000000; jq -nc '{type: "repl-mode", replMode: true}'; filler 5000000; } >"${dir}/${id}.jsonl"
    ran "${id}" "${HOME}/.claude-home"
    run "$SCRIPT" -r "${id}"
    [[ ${output} == *"CODEMODE=unset"* ]]
}

# --- --check: Code Mode where Remote Control is meant to start ---------------

@test "--check notes a home whose new sessions start in Code Mode instead of Remote Control" {
    two_accounts
    rc_on
    code_mode
    run "$SCRIPT" --check
    [ "$status" -eq 0 ]
    [ "$(grep -c 'note  new sessions here start in Code Mode, without Remote Control: setup.sh --no-code-mode turns it off' <<<"${output}")" -eq 2 ]
}

@test "--check says nothing of Code Mode when it is off, kept off, or Remote Control is not meant to start" {
    two_accounts
    code_mode
    run "$SCRIPT" --check
    [ "$status" -eq 0 ]
    [[ ${output} != *"Code Mode"* ]]
    rc_on
    code_mode
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=0 run "$SCRIPT" --check
    [[ ${output} != *"Code Mode"* ]]
    code_mode 0
    run "$SCRIPT" --check
    [[ ${output} != *"Code Mode"* ]]
}

@test "--check names the environment when Code Mode comes from there alone" {
    two_accounts
    rc_on
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1 run "$SCRIPT" --check
    [ "$status" -eq 0 ]
    [[ ${output} == *"note  sessions started from this shell start in Code Mode, without Remote Control: CLAUDE_CODE_EXPERIMENTAL_CODE_MODE is set here (a session started while settings turned it on passes it down)"* ]]
    [[ ${output} != *"setup.sh --no-code-mode"* ]]
}

# --- A CLAUDE_CONFIG_DIR left in the environment ---

# fish_universal <line>: the file fish keeps its universal variables in.
fish_universal() {
    mkdir -p "${XDG_CONFIG_HOME}/fish"
    printf '# This file contains fish universal variable definitions.\n# VERSION: 3.0\n%s\n' "$1" \
        >"${XDG_CONFIG_HOME}/fish/fish_variables"
}

# An account home as --add makes it: named after its email, everything linked.
work_and_home() {
    account "${HOME}/.claude" me@work.example claude_team Acme
    linked_home "${HOME}/.claude-me@home.example" me@home.example claude_max Personal
}

@test "--check fails a fish universal CLAUDE_CONFIG_DIR, decoded, with the command that removes it" {
    work_and_home
    local flags
    for flags in '--export ' '' '--export --path '; do
        fish_universal "SETUVAR ${flags}CLAUDE_CONFIG_DIR:${HOME}/\\x2eclaude\\x2dme\\x40home\\x2eexample"
        run "$SCRIPT" --check
        [ "$status" -eq 1 ]
        [[ ${output} == *"FAIL  fish sets CLAUDE_CONFIG_DIR=~/.claude-me@home.example in every shell"*": set -eU CLAUDE_CONFIG_DIR"* ]] || { echo "${flags}: ${output}"; false; }
        [[ ${output} == *"claude-as: 1 problem(s)"* ]] || { echo "${output}"; false; }
    done
    # Spaces (\x20) and list separators (\x1e) decode cleanly on bash 3.2 too.
    fish_universal "SETUVAR --export CLAUDE_CONFIG_DIR:/tmp/my\\x20home/\\x2eclaude\\x2dme\\x40home\\x2eexample\\x1e/other"
    run "$SCRIPT" --check
    [ "$status" -eq 1 ]
    [[ ${output} == *"FAIL  fish sets CLAUDE_CONFIG_DIR=/tmp/my home/.claude-me@home.example in every shell"* ]] || { echo "${output}"; false; }
}

@test "the command --check prints removes fish's variable" {
    require_cmd fish
    work_and_home
    env -u CLAUDE_CONFIG_DIR fish -c 'set -Ux CLAUDE_CONFIG_DIR ~/.claude-me@home.example'
    run "$SCRIPT" --check
    [ "$status" -eq 1 ]
    [[ ${output} == *"CLAUDE_CONFIG_DIR=~/.claude-me@home.example in every shell"* ]] || { echo "${output}"; false; }
    env -u CLAUDE_CONFIG_DIR fish -c 'set -eU CLAUDE_CONFIG_DIR'
    run "$SCRIPT" --check
    [ "$status" -eq 0 ] || { echo "${output}"; false; }
}

@test "--check passes over fish variables that are not CLAUDE_CONFIG_DIR" {
    work_and_home
    fish_universal $'SETUVAR --export MY_CLAUDE_CONFIG_DIR:/x\nSETUVAR note:CLAUDE_CONFIG_DIR\\x3a/x\nSETUVAR other:CLAUDE_CONFIG_DIR:/x'
    run "$SCRIPT" --check
    [ "$status" -eq 0 ] || { echo "${output}"; false; }
    [[ ${output} != *CLAUDE_CONFIG_DIR* ]]
}

@test "--check fails a CLAUDE_CONFIG_DIR launchd gives every app, on macOS only" {
    work_and_home
    export STUB_LAUNCHD="${HOME}/.claude-me@home.example"
    stub_bin uname 'echo Linux'
    run "$SCRIPT" --check
    [ "$status" -eq 0 ] || { echo "${output}"; false; }
    stub_security
    run "$SCRIPT" --check
    [ "$status" -eq 1 ]
    [[ ${output} == *"FAIL  launchd sets CLAUDE_CONFIG_DIR=~/.claude-me@home.example"*"launchctl unsetenv CLAUDE_CONFIG_DIR"* ]] || { echo "${output}"; false; }
    # Both fish and launchd set count as 2 problems.
    fish_universal "SETUVAR --export CLAUDE_CONFIG_DIR:${HOME}/\\x2eclaude\\x2dme\\x40home\\x2eexample"
    run "$SCRIPT" --check
    [ "$status" -eq 1 ]
    [[ ${output} == *"claude-as: 2 problem(s)"* ]] || { echo "${output}"; false; }
}

@test "--check only notes a CLAUDE_CONFIG_DIR of this environment, as in a session claude-as started" {
    work_and_home
    CLAUDE_CONFIG_DIR="${HOME}/.claude-me@home.example" run "$SCRIPT" --check
    [ "$status" -eq 0 ] || { echo "${output}"; false; }
    [[ ${output} == *"note  CLAUDE_CONFIG_DIR=~/.claude-me@home.example is set here"* ]]
}

@test "--check tells an item the home has of its own from one that is only missing" {
    work_and_home
    local home="${HOME}/.claude-me@home.example"
    rm "${home}/settings.json" "${home}/skills"
    echo '{}' >"${home}/settings.json"
    run "$SCRIPT" --check
    [ "$status" -eq 1 ]
    [[ ${output} == *"FAIL  settings.json is the home's own"*"move it away, then claude-as --relink"* ]]
    [[ ${output} == *"FAIL  skills is not linked to ~/.claude/skills (claude-as --relink)"* ]]
}

# inherited_in <home>: --inherited with its streams apart.
inherited_in() { CLAUDE_CONFIG_DIR=$1 run --separate-stderr "$SCRIPT" --inherited; }

@test "--inherited names the account a misnamed home runs as, on stderr alone" {
    work_and_home
    local home="${HOME}/.claude-me@work.example-2"
    linked_home "${home}" other@x.example
    inherited_in "${home}/"
    [ "$status" -eq 0 ]
    [ -z "${output}" ]
    [[ ${stderr} == *"runs as other@x.example in ~/.claude-me@work.example-2, not the account its name says; claude-as --check"* ]] || { echo "${stderr}"; false; }
}

@test "--inherited counts the shared items a home lacks" {
    work_and_home
    local home="${HOME}/.claude-me@home.example"
    rm "${home}/hooks"
    inherited_in "${home}"
    [[ ${stderr} == *"in ~/.claude-me@home.example, without the shared hooks; claude-as"* ]] || { echo "${stderr}"; false; }
    rm "${home}/skills" "${home}/settings.json"
    inherited_in "${home}"
    [[ ${stderr} == *"without the shared settings.json and 2 more; claude-as"* ]] || { echo "${stderr}"; false; }
}

@test "--inherited says nothing of a healthy home, a separate profile, or no home at all" {
    work_and_home
    account "${HOME}/.claude-work" apart@x.example
    local dir
    for dir in "" "${HOME}/.claude" "${HOME}/.claude-me@home.example" "${HOME}/.claude-me@home.example///" "${HOME}/.claude-work" /nonexistent; do
        inherited_in "${dir}"
        [ "$status" -eq 0 ]
        [ -z "${output}${stderr}" ] || { echo "'${dir}': ${output}${stderr}"; false; }
    done
    run --separate-stderr "$SCRIPT" --inherited
    [ "$status" -eq 0 ]
    [ -z "${output}${stderr}" ]
}

@test "--inherited handles a signed-out email home and paths with spaces cleanly" {
    local spaced="${BATS_TEST_TMPDIR}/my home"
    mkdir -p "${spaced}/.claude/hooks" "${spaced}/.claude-me@x.example"
    echo '{}' >"${spaced}/.claude/settings.json"
    echo '{"hasCompletedOnboarding": true}' >"${spaced}/.claude-me@x.example/.claude.json"
    HOME="${spaced}" CLAUDE_AS_SHARED="${spaced}/.claude//" CLAUDE_CONFIG_DIR="${spaced}/.claude-me@x.example//" \
        run --separate-stderr "$SCRIPT" --inherited
    [ "$status" -eq 0 ]
    [ -z "${output}" ]
    [[ ${stderr} == *"runs in ~/.claude-me@x.example, without the shared "* ]] || { echo "${stderr}"; false; }
    [[ ${stderr} != *"runs as  in"* ]] || { echo "${stderr}"; false; }
}
