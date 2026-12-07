#!/usr/bin/env bash
# session-account.sh
# Path: .claude/hooks/session-account.sh
#
# Remembers the account each session runs as, and says so when a session
# resumes as another one, or in a home named after another account.
# Claude Code keeps one login per config directory: a session's account is
# its CLAUDE_CONFIG_DIR, ~/.claude when unset. claude-as homes share the
# session history, so any account can resume any session, and nothing in
# Claude Code shows that the account changed.
#
# Events:
#   SessionStart  (every source) records the session's home and login; on a
#                 resume under another account than last time, shows both;
#                 in a home whose name says another account, says so.
#
# The record is $XDG_STATE_HOME/claude-as/sessions, one tab-separated line
# per start: session id, home, epoch seconds, account id, organization id,
# "start" (bin/claude-as adds "chosen" lines of its own, and reads them all;
# lines from before the ids stop after the epoch). An account is its ids: a
# /login inside a home changes the account while the path stays. Any error
# prints nothing and exits 0, so a session always starts.
#
# Usage:     Configured in .claude/settings.json (SessionStart)
# Platforms: macOS, Linux, Windows Git Bash

set -uo pipefail

readonly LEDGER="${XDG_STATE_HOME:-${HOME}/.local/state}/claude-as/sessions"
readonly LEDGER_MAX_BYTES=1048576
readonly LEDGER_KEEP_LINES=4000

# The email <home> is signed in with; ~/.claude keeps it beside the folder.
email_of() {
    local file="$1/.claude.json"
    [[ $1 == "${HOME}/.claude" ]] && file="${HOME}/.claude.json"
    jq -r '.oauthAccount.emailAddress // empty' "${file}" 2>/dev/null
}

# The account and organization ids <home> is signed in with, tab-separated.
ids_of() {
    local file="$1/.claude.json"
    [[ $1 == "${HOME}/.claude" ]] && file="${HOME}/.claude.json"
    jq -r '.oauthAccount // {} | select(.accountUuid and .organizationUuid)
        | "\(.accountUuid)\t\(.organizationUuid)"' "${file}" 2>/dev/null
}

# The organization name <home> is signed in to.
org_of() {
    local file="$1/.claude.json"
    [[ $1 == "${HOME}/.claude" ]] && file="${HOME}/.claude.json"
    jq -r '.oauthAccount.organizationName // empty' "${file}" 2>/dev/null
}

# The home signed in to the login <ids> names, if any home still is.
home_of_ids() {
    local h
    [[ -n $1 ]] || return 0
    for h in "${HOME}/.claude" "${HOME}"/.claude-*; do
        [[ -d ${h} && ! -L ${h} && $(ids_of "${h}") == "$1" ]] || continue
        printf '%s\n' "${h}"
        return 0
    done
}

main() {
    local input id source home last was now ids rec prev base msg="" org=""
    command -v jq >/dev/null 2>&1 || return 0
    input=$(cat) || return 0
    id=$(jq -r '.session_id // empty' <<<"${input}" 2>/dev/null) || return 0
    source=$(jq -r '.source // empty' <<<"${input}" 2>/dev/null) || return 0
    [[ ${id} =~ ^[A-Za-z0-9-]+$ ]] || return 0
    home=${CLAUDE_CONFIG_DIR:-${HOME}/.claude}
    home=${home%/}

    rec=""
    # The newest start: claude-as's own "chosen" lines say where it was sent,
    # not where it ran.
    [[ -r ${LEDGER} ]] && rec=$(awk -F'\t' -v OFS='\t' -v id="${id}" \
        '$1 == id && $6 != "chosen" { h = $2; a = $4; o = $5 } END { if (h != "") print h, a, o }' "${LEDGER}")
    ids=$(ids_of "${home}")
    [[ -n ${ids} ]] || ids=$'\t'
    mkdir -p "${LEDGER%/*}" 2>/dev/null || return 0
    printf '%s\t%s\t%s\t%s\tstart\n' "${id}" "${home}" "$(date +%s)" "${ids}" >>"${LEDGER}" 2>/dev/null || return 0
    # The trim keeps the newest lines, and each session's newest "chosen"
    # line while no later start under another login took it back (as
    # claude-as reads it): a move made months ago still holds.
    if (($(wc -c <"${LEDGER}") > LEDGER_MAX_BYTES)); then
        awk -F'\t' -v keep="${LEDGER_KEEP_LINES}" '
            NR == FNR {
                n = FNR
                if ($6 == "chosen") { c[$1] = FNR; ci[$1] = $4 FS $5 }
                else if (($1 in c) && $4 != "" && ($4 FS $5) != ci[$1]) delete c[$1]
                next
            }
            FNR > n - keep || (($1 in c) && c[$1] == FNR)' "${LEDGER}" "${LEDGER}" >"${LEDGER}.$$" \
            && mv "${LEDGER}.$$" "${LEDGER}"
    fi

    now=$(email_of "${home}")
    # claude-as names a home after its login; a /login inside it changes the
    # login and leaves the name.
    base=${home##*/}
    base=${base#.claude-}
    if [[ ${home} == "${HOME}"/.claude-* && ${base} == *@* && -n ${now} ]]; then
        base=$(lower "${base}")
        if [[ ${base} != "$(lower "${now}")" && ${base} != "$(lower "${now}")"-* ]]; then
            msg="This home, ~${home#"${HOME}"}, is signed in as ${now}, not the account its name says (a /login inside it?): claude-as --tidy renames it."
        fi
    fi
    if [[ ${source} == resume && -n ${rec} ]]; then
        last=${rec%%$'\t'*}
        prev=${rec#*$'\t'}
        was=""
        if [[ ${prev} != $'\t' ]]; then
            # Ids, not emails: one email can sign in to two organizations.
            if [[ ${prev} != "${ids}" ]]; then
                last=$(home_of_ids "${prev}")
                if [[ -z ${last} ]]; then
                    # A login no home holds now, as after a /login replaced it.
                    was="another account"
                else
                    was=$(email_of "${last}")
                    org=$(org_of "${last}")
                fi
            fi
        elif [[ ${last} != "${home}" ]]; then
            was=$(email_of "${last}")
        fi
        if [[ ${was} == "another account" && -n ${now} ]]; then
            msg="This session last ran as another account, no longer signed in here, and now runs as ${now}.${msg:+ }${msg}"
        elif [[ -n ${org} && ${was} == "${now}" ]]; then
            msg="This session last ran as ${now} in ${org} and now runs as ${now} in $(org_of "${home}").${msg:+ }${msg}"
        # Two homes signed in to one account are still that account.
        elif [[ -n ${was} && -n ${now} && ${was} != "${now}" ]]; then
            msg="This session last ran as ${was} and now runs as ${now}. To go back: /exit, then claude-as ${was} -r ${id}${msg:+ }${msg}"
        fi
    fi
    [[ -n ${msg} ]] || return 0
    jq -nc --arg m "${msg}" '{systemMessage: $m}'
}

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

main
exit 0
