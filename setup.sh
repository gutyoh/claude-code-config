#!/usr/bin/env bash
# setup.sh
# Path: claude-code-config/setup.sh
#
# Creates symlinks from this repo to ~/.claude/ for global Claude Code configuration.
# Optionally configures MCP servers, agents, and skills in user scope.
# Run this script from inside the repo directory. Safe to re-run if you move the repo.
#
# Usage: ./setup.sh [options]
#   -y, --yes              Accept all defaults without prompting
#   --no-mcp               Skip Brave Search MCP server installation
#   --no-agents            Skip agents & skills installation
#   --agent-teams          Enable agent teams (experimental)
#   --no-agent-teams       Disable agent teams
#   --code-mode            Turn on Code Mode (experimental; no Remote Control in its sessions)
#   --no-code-mode         Turn off Code Mode (default: leave it as it is)
#   --no-proxy-path        Skip proxy launcher PATH and shell shortcut setup
#   --bypass-default       Start every session in bypass permissions via settings.json (default)
#   --no-bypass-default    Leave permissions.defaultMode in settings.json alone
#   --shell PATH           Install shortcuts for this login shell (default: auto-detect
#                          from the password database, NOT $SHELL — see detect_login_shell)
#   --mcp LIST             Comma-separated MCP servers to install
#   --proxy-path           Add bin/ to PATH and install shell shortcuts (default)
#   --with-opencode        Force OpenCode parallel install (default: auto-detect)
#   --no-opencode          Skip OpenCode setup
#   --no-weekly-show-reset Hide weekly reset countdown (default)
#   --minimal              Core only (no agents, skills, MCP, agent teams, Code Mode, proxy PATH, or shell shortcuts)
#   --overwrite-settings   Replace settings.json with repo defaults
#   --skip-settings        Don't modify settings.json
#   --theme THEME          Statusline color theme (dark|light|colorblind|none)
#   --components LIST      Comma-separated statusline components
#   --bar-style STYLE      Progress bar style (text|block|smooth|gradient|thin|spark)
#   --bar-pct-inside       Show percentage inside the bar
#   --compact              Compact mode (no labels, merged tokens)
#   --no-compact           Verbose mode (labels, separate tokens)
#   --color-scope SCOPE    Color scope: percentage or full
#   --icon-style STYLE     Icon style (plain|bold|bracketed|rounded|reverse|bold-color|angle|double-bracket)
#   --weekly-show-reset    Show weekly reset countdown inline
#   -h, --help             Show this help message
#
# Platforms: macOS, Linux

set -euo pipefail

# --- Constants ---

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
readonly REPO_DIR

# Claude Code moves its whole home, .claude.json included, to CLAUDE_CONFIG_DIR
# when that is set; installing anywhere else leaves that profile unconfigured.
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-${HOME}/.claude}"
while [[ "${CLAUDE_DIR}" == */ && "${CLAUDE_DIR}" != "/" ]]; do
    CLAUDE_DIR="${CLAUDE_DIR%/}"
done
readonly CLAUDE_DIR
readonly SETTINGS_JSON="${CLAUDE_DIR}/settings.json"
if [[ -n "${CLAUDE_CONFIG_DIR:-}" ]]; then
    readonly CLAUDE_JSON="${CLAUDE_DIR}/.claude.json"
else
    readonly CLAUDE_JSON="${HOME}/.claude.json"
fi

# How settings.json commands spell the config dir. The default stays the literal
# "~/.claude" so existing settings files see no churn, and ~ keeps them portable.
claude_dir_ref() {
    if [[ -z "${CLAUDE_CONFIG_DIR:-}" ]]; then
        # shellcheck disable=SC2088 # Claude Code expands the tilde, not the shell.
        printf '%s' '~/.claude'
    elif [[ "${CLAUDE_DIR}" == "${HOME}/"* ]]; then
        printf '~/%s' "${CLAUDE_DIR#"${HOME}/"}"
    else
        printf '%s' "${CLAUDE_DIR}"
    fi
}
CLAUDE_DIR_REF="$(claude_dir_ref)"
readonly CLAUDE_DIR_REF
export CLAUDE_DIR_REF

# --- Installation Options (defaults) ---

INSTALL_AGENTS_SKILLS="true"
INSTALL_MCP_SERVERS=("brave-search" "tavily") # populated from MCP_SERVER_KEYS
SETTINGS_MODE="merge"                         # merge | overwrite | skip
STATUSLINE_THEME="dark"                       # dark | light | colorblind | none
STATUSLINE_COMPONENTS="model,usage,weekly,reset,tokens_in,tokens_out,tokens_cache,cost,burn_rate,email"
STATUSLINE_BAR_STYLE="text"
STATUSLINE_BAR_PCT_INSIDE="false"
STATUSLINE_COMPACT="true"                # Compact: no labels, merged tokens, no burn_rate in wide mode
STATUSLINE_COLOR_SCOPE="percentage"      # "percentage" = color usage only, "full" = color entire line
STATUSLINE_ICON=""                       # Prefix icon: "✻", "A\", "❋", etc. or "" for none
STATUSLINE_ICON_STYLE="plain"            # plain|bold|bracketed|rounded|reverse|bold-color|angle|double-bracket
STATUSLINE_WEEKLY_SHOW_RESET="false"     # Show weekly reset countdown inline
STATUSLINE_CC_STATUS_POSITION="inline"   # inline | newline
STATUSLINE_CC_STATUS_VISIBILITY="always" # always | problem_only
STATUSLINE_CC_STATUS_COLOR="full"        # none | full | status_only
INSTALL_AGENT_TEAMS="true"
INSTALL_CODE_MODE="" # "" leaves settings.json as it is | "true" | "false"
INSTALL_PROXY_PATH="true"
INSTALL_BYPASS_DEFAULT="true"
INSTALL_OPENCODE="auto" # "auto" | "yes" | "no" — auto = detect_opencode result
ACCEPT_DEFAULTS="false"
USER_CUSTOMIZED_STATUSLINE="false" # Set to true when user goes through TUI statusline customization

# --- Component Registry ---

readonly ALL_COMPONENT_KEYS=(
    "model" "usage" "weekly" "reset" "tokens_in" "tokens_out" "tokens_cache"
    "cost" "burn_rate" "email" "host" "cc_status" "version" "lines" "session_time" "cwd"
)

readonly ALL_COMPONENT_DESCS=(
    "Model name (opus-4.5)"
    "Session utilization (5h)"
    "Weekly utilization (7d)"
    "Reset countdown timer"
    "Input tokens count"
    "Output tokens count"
    "Cache read tokens"
    "Session cost in USD"
    "Burn rate (USD/hr)"
    "Account email address"
    "Machine name (devbox)"
    "Claude Code service status"
    "Claude Code version"
    "Lines added/removed"
    "Session elapsed time"
    "Working directory"
)

readonly DEFAULT_COMPONENT_INDICES=(0 1 2 3 4 5 6 7 8 9) # first 10

# --- Source Modules ---

_SETUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${_SETUP_DIR}/lib/setup/tui.sh"
source "${_SETUP_DIR}/lib/setup/preview.sh"
source "${_SETUP_DIR}/lib/setup/filesystem.sh"
source "${_SETUP_DIR}/lib/setup/settings.sh"
source "${_SETUP_DIR}/lib/setup/statusline-conf.sh"
source "${_SETUP_DIR}/lib/setup/mcp.sh"
source "${_SETUP_DIR}/lib/setup/opencode.sh"
source "${_SETUP_DIR}/lib/setup/cli.sh"
source "${_SETUP_DIR}/lib/setup/menu.sh"

# ============================================================================
# Main
# ============================================================================

main() {
    parse_arguments "$@"

    # Installed there, its links to ~/.claude become copies, and the settings
    # every account shares then run this one's hooks.
    if is_account_home "${CLAUDE_DIR}"; then
        echo "Error: CLAUDE_CONFIG_DIR is ${CLAUDE_DIR_REF}, an account home that shares ~/.claude." >&2
        echo "Install into ~/.claude, which every account uses: env -u CLAUDE_CONFIG_DIR ./setup.sh" >&2
        exit 2
    fi

    echo "Claude Code Config Setup"
    echo "========================"
    echo "Repo location: ${REPO_DIR}"
    echo ""

    # Check prerequisites
    echo "Checking prerequisites..."

    check_prerequisite "jq" "jq" "false" "required for IDE diagnostics hook and file suggestion"
    check_prerequisite "python3" "python3" "true" ""
    check_prerequisite "fd" "fd" "false" "optional: for faster file suggestions"
    check_prerequisite "fzf" "fzf" "false" "optional: for faster file suggestions"

    echo ""

    # Show interactive menu (unless --yes flag was passed)
    if [[ "${ACCEPT_DEFAULTS}" == "false" ]]; then
        show_install_menu
    fi

    echo ""

    local step=0

    # --- Create symlinks ---
    step=$((step + 1))
    mkdir -p "${CLAUDE_DIR}"

    echo "Step ${step}: Installing managed entries..."

    install_managed_entries "${REPO_DIR}/.claude/hooks" "${CLAUDE_DIR}/hooks" "hooks"
    install_managed_entries "${REPO_DIR}/.claude/scripts" "${CLAUDE_DIR}/scripts" "scripts"

    # --- Install bin/ utilities to PATH ---
    local bin_dir="${HOME}/.local/bin"
    mkdir -p "${bin_dir}"
    if [[ -x "${REPO_DIR}/bin/mcp-key-rotate" ]]; then
        ln -sf "${REPO_DIR}/bin/mcp-key-rotate" "${bin_dir}/mcp-key-rotate"
        echo "  ✓ ~/.local/bin/mcp-key-rotate -> ${REPO_DIR}/bin/mcp-key-rotate"
    else
        echo "  ⚠ bin/mcp-key-rotate not found or not executable (skipping)"
        echo "    Run: chmod +x ${REPO_DIR}/bin/mcp-key-rotate"
    fi

    if [[ -x "${REPO_DIR}/bin/mcp-env-inject" ]]; then
        ln -sf "${REPO_DIR}/bin/mcp-env-inject" "${bin_dir}/mcp-env-inject"
        echo "  ✓ ~/.local/bin/mcp-env-inject -> ${REPO_DIR}/bin/mcp-env-inject"
    else
        echo "  ⚠ bin/mcp-env-inject not found or not executable (skipping)"
        echo "    Run: chmod +x ${REPO_DIR}/bin/mcp-env-inject"
    fi

    if [[ -x "${REPO_DIR}/bin/mcp-fnox-inject" ]]; then
        ln -sf "${REPO_DIR}/bin/mcp-fnox-inject" "${bin_dir}/mcp-fnox-inject"
        echo "  ✓ ~/.local/bin/mcp-fnox-inject -> ${REPO_DIR}/bin/mcp-fnox-inject"
    else
        echo "  ⚠ bin/mcp-fnox-inject not found or not executable (skipping)"
        echo "    Run: chmod +x ${REPO_DIR}/bin/mcp-fnox-inject"
    fi

    if [[ -x "${REPO_DIR}/bin/claude-permissions-audit" ]]; then
        ln -sf "${REPO_DIR}/bin/claude-permissions-audit" "${bin_dir}/claude-permissions-audit"
        echo "  ✓ ~/.local/bin/claude-permissions-audit -> ${REPO_DIR}/bin/claude-permissions-audit"
    else
        echo "  ⚠ bin/claude-permissions-audit not found or not executable (skipping)"
        echo "    Run: chmod +x ${REPO_DIR}/bin/claude-permissions-audit"
    fi

    if [[ -x "${REPO_DIR}/bin/claude-secret-guard" ]]; then
        ln -sf "${REPO_DIR}/bin/claude-secret-guard" "${bin_dir}/claude-secret-guard"
        echo "  ✓ ~/.local/bin/claude-secret-guard -> ${REPO_DIR}/bin/claude-secret-guard"
    else
        echo "  ⚠ bin/claude-secret-guard not found or not executable (skipping)"
        echo "    Run: chmod +x ${REPO_DIR}/bin/claude-secret-guard"
    fi

    if [[ -x "${REPO_DIR}/bin/claude-proxy" ]]; then
        ln -sf "${REPO_DIR}/bin/claude-proxy" "${bin_dir}/claude-proxy"
        echo "  ✓ ~/.local/bin/claude-proxy -> ${REPO_DIR}/bin/claude-proxy"
    else
        echo "  ⚠ bin/claude-proxy not found or not executable (skipping)"
        echo "    Run: chmod +x ${REPO_DIR}/bin/claude-proxy"
    fi

    if [[ -x "${REPO_DIR}/bin/claude-as" ]]; then
        ln -sf "${REPO_DIR}/bin/claude-as" "${bin_dir}/claude-as"
        echo "  ✓ ~/.local/bin/claude-as -> ${REPO_DIR}/bin/claude-as"
    else
        echo "  ⚠ bin/claude-as not found or not executable (skipping)"
        echo "    Run: chmod +x ${REPO_DIR}/bin/claude-as"
    fi

    if [[ "${INSTALL_AGENTS_SKILLS}" == "true" ]]; then
        install_managed_entries "${REPO_DIR}/.claude/skills" "${CLAUDE_DIR}/skills" "skills"
        install_managed_entries "${REPO_DIR}/.claude/agents" "${CLAUDE_DIR}/agents" "agents"
    else
        echo "  ⊘ Skipping agents & skills (not selected)"
    fi

    echo ""

    # --- Configure settings.json ---
    if [[ "${SETTINGS_MODE}" == "overwrite" ]]; then
        step=$((step + 1))
        echo "Step ${step}: Overwriting settings.json with repo defaults..."
        echo ""

        write_repo_settings "${REPO_DIR}/.claude/settings.json" "${SETTINGS_JSON}"
        echo "  ✓ settings.json replaced with repo defaults"

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Configuring file suggestion (user scope)..."
        echo ""

        if command -v fd &>/dev/null && command -v fzf &>/dev/null; then
            configure_file_suggestion
        else
            echo "  ⚠ Skipping file suggestion (fd and fzf not installed)"
            echo "    Install with: brew install fd fzf  # macOS"
            echo "                  sudo apt-get install fd-find fzf  # Ubuntu/Debian"
        fi

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Configuring statusline config..."
        echo ""

        configure_statusline_conf "true"

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Configuring agent teams..."
        echo ""

        configure_agent_teams

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Configuring Code Mode..."
        echo ""

        configure_code_mode

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Pinning the Bash tool shell..."
        echo ""

        configure_bash_shell

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Removing retired claude-sync session hooks..."
        echo ""

        remove_legacy_claude_sync_hooks

        echo ""

    elif [[ "${SETTINGS_MODE}" == "merge" ]]; then
        step=$((step + 1))
        echo "Step ${step}: Configuring hooks (user scope)..."
        echo ""

        if [[ ! -f "${SETTINGS_JSON}" ]]; then
            echo "  Creating ${CLAUDE_DIR_REF}/settings.json with default hooks..."
            write_default_settings "${SETTINGS_JSON}"
            echo "  ✓ IDE diagnostics hook configured"
        else
            configure_ide_hook
        fi
        configure_session_name_hooks
        configure_public_text_guard_hook
        configure_transcript_retention
        configure_session_privacy

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Configuring file suggestion (user scope)..."
        echo ""

        if command -v fd &>/dev/null && command -v fzf &>/dev/null; then
            configure_file_suggestion
        else
            echo "  ⚠ Skipping file suggestion (fd and fzf not installed)"
            echo "    Install with: brew install fd fzf  # macOS"
            echo "                  sudo apt-get install fd-find fzf  # Ubuntu/Debian"
        fi

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Configuring statusline (user scope)..."
        echo ""

        configure_statusline

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Configuring statusline config..."
        echo ""

        configure_statusline_conf "${USER_CUSTOMIZED_STATUSLINE}"

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Configuring agent teams..."
        echo ""

        configure_agent_teams

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Configuring Code Mode..."
        echo ""

        configure_code_mode

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Pinning the Bash tool shell..."
        echo ""

        configure_bash_shell

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Removing retired claude-sync session hooks..."
        echo ""

        remove_legacy_claude_sync_hooks

    else
        step=$((step + 1))
        echo "Step ${step}: Skipping settings.json configuration (not selected)"
        [[ -z "${INSTALL_CODE_MODE}" ]] \
            || echo "  ⚠ --code-mode and --no-code-mode do nothing with --skip-settings: settings.json is left alone"
    fi

    echo ""

    # --- Configure proxy launcher PATH and shell shortcuts ---
    if [[ "${INSTALL_PROXY_PATH}" == "true" ]]; then
        step=$((step + 1))
        echo "Step ${step}: Configuring proxy launcher PATH and shell shortcuts..."
        echo ""

        configure_proxy_path
    else
        step=$((step + 1))
        echo "Step ${step}: Skipping proxy launcher PATH and shell shortcuts (not selected)"
    fi

    echo ""

    # --- Start sessions in bypass permissions ---
    if [[ "${INSTALL_BYPASS_DEFAULT}" == "true" && "${SETTINGS_MODE}" != "skip" && -f "${SETTINGS_JSON}" ]]; then
        step=$((step + 1))
        echo "Step ${step}: Starting sessions in bypass permissions..."
        echo ""

        configure_permission_mode

        echo ""
    fi

    # --- Configure MCP servers ---
    if [[ ${#INSTALL_MCP_SERVERS[@]} -gt 0 ]]; then
        step=$((step + 1))
        echo "Step ${step}: Configuring MCP servers (user scope)..."
        echo ""

        configure_mcp_servers

        echo ""

        step=$((step + 1))
        echo "Step ${step}: Environment variables"
        echo ""

        check_mcp_env_vars
    else
        step=$((step + 1))
        echo "Step ${step}: Skipping MCP servers (not selected)"
    fi

    echo ""

    # --- Configure OpenCode parallel install ---
    local _opencode_resolved="no"
    case "${INSTALL_OPENCODE}" in
        yes)
            _opencode_resolved="yes"
            ;;
        no)
            _opencode_resolved="no"
            ;;
        auto)
            if detect_opencode; then
                _opencode_resolved="yes"
            else
                _opencode_resolved="no"
            fi
            ;;
    esac

    if [[ "${_opencode_resolved}" == "yes" ]]; then
        step=$((step + 1))
        echo "Step ${step}: Configuring OpenCode (parallel install)..."
        echo ""
        configure_opencode
    else
        step=$((step + 1))
        echo "Step ${step}: Skipping OpenCode setup ($(opencode_detect_label))"
    fi

    echo ""
    echo "========================================"
    echo "Setup complete!"
    echo "========================================"
    echo ""
    echo "Verify in any project:"
    echo "  cd ~/some-project"
    echo "  claude"
    echo "  > /help           # Should show available skills"

    if [[ ${#INSTALL_MCP_SERVERS[@]} -gt 0 ]]; then
        local _mcp_key
        for _mcp_key in "${INSTALL_MCP_SERVERS[@]}"; do
            case "${_mcp_key}" in
                brave-search) echo "  > /brave-search   # Test Brave Search MCP" ;;
                tavily) echo "  > /tavily-search  # Test Tavily MCP" ;;
            esac
        done
        echo ""
        echo "To check MCP server status:"
        echo "  claude mcp list"
    fi

    if [[ "${_opencode_resolved}" == "yes" ]]; then
        echo ""
        echo "OpenCode verify:"
        echo "  cd ~/some-project"
        echo "  opencode"
        echo "  Tab to switch agents — translated subagents available via @"
        echo "  Config: ${OPENCODE_JSON}"
    fi
}

# Source guard: only run main() when executed directly, not when sourced
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
