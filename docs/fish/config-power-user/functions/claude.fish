function claude --description 'Claude Code with proxy launcher defaults'
    # setup.sh installs this natively for a fish login shell; this copy is the
    # reference for a manual/copy install. Keep the two in sync.
    # Starts in bypass permissions unless the arguments name a mode
    # (__claude_launch_mode.fish); a first -a, --yolo, --unsafe, --bypass or
    # -adskp is dropped.
    # A resumed session runs as its account (__claude_as_home), also when
    # herdr resumes it after a restart; one claude-as moved to another account
    # by name stays there past Claude Code's question (claude-as --moved). It
    # keeps its own name in Remote Control (claude-as --rc-name).

    set -l home (__claude_as_home $argv)
    # Outside any block: a variable set in one ends with it.
    test -n "$home"; and set -lx CLAUDE_CONFIG_DIR $home
    # Claude Code's account question stays off only for a session claude-as
    # moved (claude-as --moved), and is decided here, never inherited.
    set -l dialog env -u CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG
    command -q claude-as; and command claude-as --moved $argv >/dev/null 2>&1
    and set dialog env CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1

    set -l rest $argv
    if contains -- "$argv[1]" -a --yolo --unsafe --bypass -adskp
        set -e rest[1]
    end
    set -l mode (__claude_launch_mode $rest)

    set -l rc_name
    set -l host_alias
    if command -q claude-as
        set rc_name (command claude-as --rc-name $rest 2>/dev/null)
        set host_alias (command claude-as --host-alias 2>/dev/null)
    end
    # In front: an option after a `--` or a prompt would not be read as one.
    test -n "$rc_name"; and set rest --remote-control $rc_name $rest
    # Outside any block, as CLAUDE_CONFIG_DIR above.
    test -z "$CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX"; and test -n "$host_alias"
    and set -lx CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX claude-$host_alias
    command $dialog claude $mode $rest
end
