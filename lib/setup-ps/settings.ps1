# settings.ps1 -- IDE hook, file suggestion, statusline, agent teams and Code Mode settings
# Path: lib/setup-ps/settings.ps1
# Dot-sourced by setup.ps1 -- do not execute directly.
#
# PowerShell port of lib/setup/settings.sh
# Uses Update-* verb (approved, no ShouldProcess trigger).

function Update-IdeHook {
    <#
    .SYNOPSIS
    Add the IDE diagnostics hook to settings.json (merge mode).
    #>
    try {
        $settings = Read-Utf8Text $script:SettingsJson | ConvertFrom-Json
        $hookExists = $false

        if ($settings.hooks -and $settings.hooks.PreToolUse) {
            foreach ($hook in $settings.hooks.PreToolUse) {
                if ($hook.matcher -eq "mcp__ide__getDiagnostics") {
                    $hookExists = $true
                    break
                }
            }
        }

        if ($hookExists) {
            Write-Status "  + IDE diagnostics hook already configured" -Color Green
        }
        else {
            Write-Status "  Adding IDE diagnostics hook to existing settings..."

            if (-not $settings.hooks) {
                $settings | Add-Member -NotePropertyName "hooks" -NotePropertyValue ([PSCustomObject]@{}) -Force
            }
            if (-not $settings.hooks.PreToolUse) {
                $settings.hooks | Add-Member -NotePropertyName "PreToolUse" -NotePropertyValue @() -Force
            }

            $ideHook = [PSCustomObject]@{
                matcher = "mcp__ide__getDiagnostics"
                hooks   = @(
                    [PSCustomObject]@{
                        type    = "command"
                        command = "$(Get-ClaudeConfigDirRef)/hooks/open-file-in-ide.sh"
                    }
                )
            }

            $preToolUse = [System.Collections.ArrayList]@($settings.hooks.PreToolUse)
            [void]$preToolUse.Add($ideHook)
            $settings.hooks.PreToolUse = @($preToolUse)

            Write-JsonFile -Path $script:SettingsJson -InputObject $settings
            Write-Status "  + IDE diagnostics hook added" -Color Green
        }
    }
    catch {
        Write-Status "  ! Failed to add hook: $_" -Color Yellow
    }
}

function Update-SessionNameHook {
    <#
    .SYNOPSIS
    Add the session naming, account and remote title hooks to settings.json
    (merge mode); an entry already naming hooks/session-name.sh,
    session-account.sh or session-remote-title.sh is left as it is.
    #>
    try {
        $settings = Read-Utf8Text $script:SettingsJson | ConvertFrom-Json
        if (-not $settings.hooks) {
            $settings | Add-Member -NotePropertyName "hooks" -NotePropertyValue ([PSCustomObject]@{}) -Force
        }

        $added = 0
        foreach ($wanted in @(
                @{ Event = "SessionStart"; Matcher = "startup"; Script = "session-name.sh" },
                @{ Event = "UserPromptSubmit"; Matcher = ""; Script = "session-name.sh" },
                @{ Event = "SessionStart"; Matcher = ""; Script = "session-account.sh" },
                @{ Event = "SessionStart"; Matcher = ""; Script = "session-remote-title.sh" },
                @{ Event = "UserPromptSubmit"; Matcher = ""; Script = "session-remote-title.sh" }
            )) {
            $entries = @($settings.hooks.($wanted.Event) | Where-Object { $_ })
            $present = $false
            foreach ($entry in $entries) {
                foreach ($hook in @($entry.hooks)) {
                    if ($hook.command -like "*$($wanted.Script)*") { $present = $true }
                }
            }
            if ($present) { continue }

            $entry = [PSCustomObject]@{
                matcher = $wanted.Matcher
                hooks   = @(
                    [PSCustomObject]@{
                        type    = "command"
                        command = "$(Get-ClaudeConfigDirRef)/hooks/$($wanted.Script)"
                        timeout = 5
                    }
                )
            }
            $list = [System.Collections.ArrayList]@($entries)
            [void]$list.Add($entry)
            $settings.hooks | Add-Member -NotePropertyName $wanted.Event -NotePropertyValue @($list) -Force
            $added++
        }

        if ($added -gt 0) {
            Write-JsonFile -Path $script:SettingsJson -InputObject $settings
            Write-Status "  + Session hooks added" -Color Green
        }
        else {
            Write-Status "  + Session hooks already configured" -Color Green
        }
    }
    catch {
        Write-Status "  ! Failed to add session hooks: $_" -Color Yellow
    }
}

function Update-PublicTextGuardHook {
    <#
    .SYNOPSIS
    Add hooks/guard-public-text.sh on Bash calls (merge mode); it acts only once
    CLAUDE_LEAK_GUARD names a scanner. An entry already naming it stays as it is.
    #>
    try {
        $settings = Read-Utf8Text $script:SettingsJson | ConvertFrom-Json
        if (-not $settings.hooks) {
            $settings | Add-Member -NotePropertyName "hooks" -NotePropertyValue ([PSCustomObject]@{}) -Force
        }
        $entries = @($settings.hooks.PreToolUse | Where-Object { $_ })
        foreach ($entry in $entries) {
            foreach ($hook in @($entry.hooks)) {
                if ($hook.command -like "*guard-public-text.sh*") {
                    Write-Status "  + Public text guard hook already configured" -Color Green
                    return
                }
            }
        }
        $entry = [PSCustomObject]@{
            matcher = "Bash"
            hooks   = @(
                [PSCustomObject]@{
                    type    = "command"
                    command = "$(Get-ClaudeConfigDirRef)/hooks/guard-public-text.sh"
                    timeout = 30
                }
            )
        }
        $list = [System.Collections.ArrayList]@($entries)
        [void]$list.Add($entry)
        $settings.hooks | Add-Member -NotePropertyName "PreToolUse" -NotePropertyValue @($list) -Force
        Write-JsonFile -Path $script:SettingsJson -InputObject $settings
        Write-Status "  + Public text guard hook added" -Color Green
    }
    catch {
        Write-Status "  ! Failed to add the public text guard hook: $_" -Color Yellow
    }
}

function Update-TranscriptRetention {
    <#
    .SYNOPSIS
    Keep session transcripts for a century unless the user chose a period.
    Claude Code otherwise deletes them after 30 days, and --resume with them.
    #>
    try {
        $settings = Read-Utf8Text $script:SettingsJson | ConvertFrom-Json
        if ($null -ne $settings.PSObject.Properties['cleanupPeriodDays']) {
            Write-Status "  + Transcript retention already set ($($settings.cleanupPeriodDays) days)" -Color Green
        }
        else {
            $settings | Add-Member -NotePropertyName "cleanupPeriodDays" -NotePropertyValue 36500 -Force
            Write-JsonFile -Path $script:SettingsJson -InputObject $settings
            Write-Status "  + Transcripts kept for 36500 days" -Color Green
        }
    }
    catch {
        Write-Status "  ! Failed to set transcript retention: $_" -Color Yellow
    }
}

function Update-PermissionMode {
    <#
    .SYNOPSIS
    Resumes and direct runs start in bypass too; a mode the user set
    stays, and nothing is written as root outside a sandbox.
    Port of configure_permission_mode from lib/setup/settings.sh.
    #>
    # $IsWindows does not exist in Windows PowerShell 5.1, which runs only on Windows.
    $unix = $PSVersionTable.PSEdition -eq "Core" -and -not $IsWindows
    if ($unix -and "$(& id -u)".Trim() -eq "0" -and $env:IS_SANDBOX -ne "1") {
        Write-Status "  - Running as root: Claude Code refuses bypass permissions there, so" -Color DarkGray
        Write-Status "    permissions.defaultMode is left alone (set IS_SANDBOX=1 in a sandbox)" -Color DarkGray
        return
    }
    try {
        $settings = Read-Utf8Text $script:SettingsJson | ConvertFrom-Json
        if ($null -eq $settings.PSObject.Properties['permissions']) {
            $settings | Add-Member -NotePropertyName "permissions" -NotePropertyValue ([pscustomobject]@{}) -Force
        }
        if ($null -ne $settings.permissions.PSObject.Properties['defaultMode']) {
            Write-Status "  + Permission mode already set ($($settings.permissions.defaultMode))" -Color Green
        }
        else {
            $settings.permissions | Add-Member -NotePropertyName "defaultMode" -NotePropertyValue "bypassPermissions" -Force
            Write-JsonFile -Path $script:SettingsJson -InputObject $settings
            Write-Status "  + Sessions start in bypass permissions (permissions.defaultMode)" -Color Green
        }
    }
    catch {
        Write-Status "  ! Failed to set the permission mode: $_" -Color Yellow
    }
}

function Update-SessionPrivacy {
    <#
    .SYNOPSIS
    Commits and pull requests name no claude.ai session link unless the user
    set sessionUrl, and a hand-registered stop-nudge hook, which the
    config-hooks plugin now runs, is removed so it never runs twice.
    #>
    try {
        $settings = Read-Utf8Text $script:SettingsJson | ConvertFrom-Json
        if ($null -eq $settings.PSObject.Properties['attribution']) {
            $settings | Add-Member -NotePropertyName "attribution" -NotePropertyValue ([pscustomobject]@{}) -Force
        }
        if ($null -ne $settings.attribution.PSObject.Properties['sessionUrl']) {
            Write-Status "  + Session links already set (sessionUrl $($settings.attribution.sessionUrl))" -Color Green
        }
        else {
            $settings.attribution | Add-Member -NotePropertyName "sessionUrl" -NotePropertyValue $false -Force
            Write-Status "  + Commits and pull requests name no session link" -Color Green
        }
        $hooks = $settings.PSObject.Properties['hooks']
        if ($null -ne $hooks -and $null -ne $settings.hooks.PSObject.Properties['Stop']) {
            $kept = @()
            $removed = $false
            foreach ($group in @($settings.hooks.Stop)) {
                $rest = @(@($group.hooks) | Where-Object { -not ([string]$_.command).EndsWith('hooks/stop-nudge.sh') })
                if ($rest.Count -ne @($group.hooks).Count) { $removed = $true }
                if ($rest.Count -gt 0) {
                    $group.hooks = $rest
                    $kept += $group
                }
            }
            if ($removed) {
                if ($kept.Count -gt 0) { $settings.hooks.Stop = $kept }
                else { $settings.hooks.PSObject.Properties.Remove('Stop') }
                Write-Status "  + Removed a hand-registered stop-nudge hook; the config-hooks plugin runs it" -Color Green
            }
        }
        Write-JsonFile -Path $script:SettingsJson -InputObject $settings
    }
    catch {
        Write-Status "  ! Failed to set session privacy: $_" -Color Yellow
    }
}

function Update-FileSuggestion {
    <#
    .SYNOPSIS
    Add file suggestion configuration to settings.json.
    #>
    try {
        $settings = Read-Utf8Text $script:SettingsJson | ConvertFrom-Json

        if ($settings.fileSuggestion) {
            Write-Status "  + File suggestion already configured" -Color Green
        }
        else {
            Write-Status "  Adding file suggestion to settings..."

            # Windows always has powershell.exe; elsewhere only pwsh exists.
            $shell = "pwsh"
            if (Test-WindowsHost) { $shell = "powershell.exe" }

            $settings | Add-Member -NotePropertyName "fileSuggestion" -NotePropertyValue ([PSCustomObject]@{
                    type    = "command"
                    command = "${shell} -NoProfile -File `"$(Get-ClaudeConfigDirRef)/scripts/file-suggestion.ps1`""
                }) -Force

            Write-JsonFile -Path $script:SettingsJson -InputObject $settings
            Write-Status "  + File suggestion configured (PowerShell)" -Color Green
        }
    }
    catch {
        Write-Status "  ! Failed to add file suggestion: $_" -Color Yellow
    }
}

function Update-Statusline {
    <#
    .SYNOPSIS
    Add statusline configuration to settings.json.
    #>
    try {
        $settings = Read-Utf8Text $script:SettingsJson | ConvertFrom-Json

        # Redraws on a timer too, so an idle session keeps its countdowns moving
        # and picks up usage other sessions spent. Another statusline is left alone.
        if ($settings.statusLine) {
            $line = $settings.statusLine
            if ($null -eq $line.PSObject.Properties['refreshInterval'] -and "$($line.command)" -like '*/scripts/statusline.sh') {
                $line | Add-Member -NotePropertyName "refreshInterval" -NotePropertyValue 60 -Force
                Write-JsonFile -Path $script:SettingsJson -InputObject $settings
                Write-Status "  + Statusline refreshes every 60s" -Color Green
            }
            else {
                Write-Status "  + Statusline already configured" -Color Green
            }
        }
        else {
            Write-Status "  Adding statusline to settings..."

            $settings | Add-Member -NotePropertyName "statusLine" -NotePropertyValue ([PSCustomObject]@{
                    type    = "command"
                    command         = "$(Get-ClaudeConfigDirRef)/scripts/statusline.sh"
                    padding         = 0
                    refreshInterval = 60
                }) -Force

            Write-JsonFile -Path $script:SettingsJson -InputObject $settings
            Write-Status "  + Statusline configured" -Color Green
        }
    }
    catch {
        Write-Status "  ! Failed to add statusline: $_" -Color Yellow
    }
}

# What Claude Code reads as an on flag.
$script:FlagOnValues = @("1", "true", "yes", "on")

function Set-SettingsEnvFlag {
    <#
    .SYNOPSIS
    Set env.<Name> to "1" in settings.json when -Enabled (a value Claude Code
    already reads as on stays), remove it otherwise, and an env left empty:
    one switch per experimental feature.
    #>
    param(
        [string]$Name,
        [bool]$Enabled,
        [string]$Label
    )

    try {
        $settings = Read-Utf8Text $script:SettingsJson | ConvertFrom-Json
        $present = $settings.env -and $settings.env.PSObject.Properties[$Name]

        if ($Enabled) {
            if ($present -and $script:FlagOnValues -contains "$($settings.env.$Name)".Trim().ToLower()) {
                Write-Status "  + ${Label} already enabled" -Color Green
                return
            }
            if (-not $settings.env) {
                $settings | Add-Member -NotePropertyName "env" -NotePropertyValue ([PSCustomObject]@{}) -Force
            }
            $settings.env | Add-Member -NotePropertyName $Name -NotePropertyValue "1" -Force
            Write-JsonFile -Path $script:SettingsJson -InputObject $settings
            Write-Status "  + ${Label} enabled" -Color Green
        }
        elseif ($present) {
            $settings.env.PSObject.Properties.Remove($Name)
            if ($settings.env.PSObject.Properties.Count -eq 0) {
                $settings.PSObject.Properties.Remove("env")
            }
            Write-JsonFile -Path $script:SettingsJson -InputObject $settings
            Write-Status "  + ${Label} disabled (removed from settings)" -Color Green
        }
        else {
            Write-Status "  - ${Label} not enabled (nothing to remove)" -Color DarkGray
        }
    }
    catch {
        Write-Status "  ! Failed to configure $($Label.ToLower()): $_" -Color Yellow
    }
}

function Update-AgentTeam {
    <#
    .SYNOPSIS
    Enable or disable agent teams in settings.json env block.
    #>
    Set-SettingsEnvFlag -Name "CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS" -Enabled $script:InstallAgentTeamsFlag -Label "Agent teams"
}

function Test-SettingsEnvFlag {
    <#
    .SYNOPSIS
    Whether settings.json turns env.<Name> on, read as Claude Code reads a flag.
    #>
    param([string]$Name)

    try {
        $settings = Read-Utf8Text $script:SettingsJson | ConvertFrom-Json
        return [bool]($settings.env -and $script:FlagOnValues -contains "$($settings.env.$Name)".Trim().ToLower())
    }
    catch {
        return $false
    }
}

function Update-CodeMode {
    <#
    .SYNOPSIS
    Turn Code Mode on or off only when asked ($script:InstallCodeModeFlag
    $true or $false): its sessions run without Remote Control, so a rerun
    never flips it. Claude Code asks each account once before its first
    Code Mode session.
    #>
    $name = "CLAUDE_CODE_EXPERIMENTAL_CODE_MODE"
    if ($null -ne $script:InstallCodeModeFlag) {
        Set-SettingsEnvFlag -Name $name -Enabled $script:InstallCodeModeFlag -Label "Code Mode"
    }
    elseif (Test-SettingsEnvFlag -Name $name) {
        Write-Status "  - Code Mode left on (-NoCodeMode turns it off)" -Color DarkGray
    }
    else {
        Write-Status "  - Code Mode left off (-CodeMode turns it on; its sessions run without Remote Control)" -Color DarkGray
    }
}

function Copy-RepoSetting {
    <#
    .SYNOPSIS
    Replace settings.json with the repo defaults (overwrite mode).
    Command paths are rewritten when CLAUDE_CONFIG_DIR moves the config dir.
    #>
    $text = Read-Utf8Text (Join-Path (Join-Path $script:RepoDir ".claude") "settings.json")
    $ref = Get-ClaudeConfigDirRef
    if ($ref -ne "~/.claude") {
        $text = $text.Replace("~/.claude/", "${ref}/")
    }
    Write-Utf8Text -Path $script:SettingsJson -Content $text
}

function Get-ClaudeProxyCompanion {
    <#
    .SYNOPSIS
    Text of ~/.local/bin/claude-proxy.ps1, which forwards to the bash shim.
    #>
    return @'
<#
.SYNOPSIS
  PowerShell companion shim for claude-proxy. Auto-generated by setup.ps1.
#>
# No param block: bound parameters would capture claude-proxy's own -p and -m.

$bashShim = Join-Path $PSScriptRoot 'claude-proxy'
if (-not (Test-Path -LiteralPath $bashShim)) {
    Write-Error "claude-proxy bash shim not found at $bashShim. Run setup.ps1 first."
    exit 1
}

# Git Bash first: WSL's System32\bash.exe cannot see C:/ paths.
$bash = $null
foreach ($candidate in @(
        $env:CLAUDE_CODE_GIT_BASH_PATH,
        "$env:ProgramFiles\Git\bin\bash.exe",
        "${env:ProgramFiles(x86)}\Git\bin\bash.exe",
        "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe")) {
    if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
        $bash = $candidate
        break
    }
}
if (-not $bash) {
    $found = Get-Command bash -CommandType Application -ErrorAction SilentlyContinue |
        Where-Object { $_.Source -notmatch '[\\/]System32[\\/]' } | Select-Object -First 1
    if ($found) { $bash = $found.Source }
}
if (-not $bash) {
    Write-Error "bash not found. Install Git for Windows (https://git-scm.com/download/win)."
    exit 1
}

& $bash $bashShim @args
exit $LASTEXITCODE
'@
}

$script:ShortcutBeginMarker = "# claude-code-config: claude launch shortcuts"
$script:ShortcutEndMarker = "# claude-code-config: end claude launch shortcuts"

function Get-ClaudeShortcutBlock {
    <#
    .SYNOPSIS
    The claude / clp functions written into the PowerShell profile.
    Port of the block configure_claude_shortcuts writes in lib/setup/settings.sh.
    #>
    return @'
# claude-code-config: claude launch shortcuts
# claude and clp start in bypass permissions (--dangerously-skip-permissions),
# unless the arguments choose a permission mode themselves. -a, --yolo,
# --unsafe, --bypass or -adskp first is accepted and changes nothing.
# A resumed session runs as the account it last ran as.

# The permission flag a launch adds: bypass, or only bypass on Shift+Tab when
# the arguments before any -- choose a mode, which bypass would override.
function Get-ClaudeLaunchMode([object[]]$Arguments) {
    foreach ($arg in @($Arguments)) {
        $text = [string]$arg
        if ($text -ceq "--") { break }
        if ($text -ceq "--permission-mode" -or $text.StartsWith("--permission-mode=", [System.StringComparison]::Ordinal) -or
            $text -ceq "--allow-dangerously-skip-permissions" -or $text -ceq "--dangerously-skip-permissions") {
            return "--allow-dangerously-skip-permissions"
        }
    }
    return "--dangerously-skip-permissions"
}

function claude {
    $rest = @($args)
    if ($rest.Count -gt 0 -and @("-a", "--yolo", "--unsafe", "--bypass", "-adskp") -ccontains [string]$rest[0]) {
        $rest = @($rest | Select-Object -Skip 1)
    }
    $mode = Get-ClaudeLaunchMode $rest
    $exe = Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $exe) {
        Write-Error "claude not found on PATH. Install: irm https://claude.ai/install.ps1 | iex"
        return
    }
    $configDir = Get-ClaudeSessionHome $rest
    # In front: an option after a -- or a prompt would not be read as one.
    $rcName = Get-ClaudeRemoteControlName $rest $configDir
    if ($rcName) { $rest = @("--remote-control", $rcName) + $rest }
    $prefix = $null
    if (-not $env:CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX) {
        $hostAlias = Get-ClaudeHostAlias $configDir
        if ($hostAlias) { $prefix = "claude-$hostAlias" }
    }
    if ($configDir) {
        [Console]::Error.WriteLine("claude: as the session last ran, in $configDir")
        $env:CLAUDE_CONFIG_DIR = $configDir
    }
    if ($prefix) { $env:CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX = $prefix }
    # Claude Code's account question is never inherited from the session that
    # started this shell; this function cannot tell a session claude-as moved.
    $dialog = $env:CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG
    if ($null -ne $dialog) { Remove-Item Env:CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG }
    try { & $exe.Source $mode @rest }
    finally {
        if ($configDir) { Remove-Item Env:CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue }
        if ($prefix) { Remove-Item Env:CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX -ErrorAction SilentlyContinue }
        if ($null -ne $dialog) { $env:CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG = $dialog }
    }
}

# The home a resumed session last ran in, from the record
# hooks/session-account.sh keeps, as claude-as --where finds it: for
# --resume <id>, or --continue's newest session in this folder. Nothing when
# CLAUDE_CONFIG_DIR is set, or the session last ran in ~/.claude.
function Get-ClaudeSessionHome([object[]]$Arguments) {
    if ($env:CLAUDE_CONFIG_DIR) { return $null }
    $id = Get-ClaudeResumedId $Arguments
    $state = $env:XDG_STATE_HOME
    if (-not $state) { $state = Join-Path $HOME ".local/state" }
    $ledger = Join-Path $state "claude-as/sessions"
    if (-not $id -or -not (Test-Path -LiteralPath $ledger)) { return $null }
    $last = $null
    foreach ($line in [System.IO.File]::ReadAllLines($ledger)) {
        $fields = $line -split "`t"
        if ($fields[0] -ceq $id) { $last = $fields[1] }
    }
    if (-not $last -or $last -eq (Join-Path $HOME ".claude")) { return $null }
    if (-not (Test-Path -LiteralPath $last -PathType Container)) { return $null }
    return $last
}

# The session id the arguments resume: --resume <id>, --resume=<id>, or
# --continue's newest session in this folder; nothing otherwise.
function Get-ClaudeResumedId([object[]]$Arguments) {
    $id = $null
    $continued = $false
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $arg = [string]$Arguments[$i]
        if (($arg -ceq "-r" -or $arg -ceq "--resume") -and $i + 1 -lt $Arguments.Count -and
            -not ([string]$Arguments[$i + 1]).StartsWith("-")) {
            $id = [string]$Arguments[$i + 1]
            break
        }
        if ($arg.StartsWith("--resume=")) { $id = $arg.Substring(9); break }
        if ($arg -ceq "-c" -or $arg -ceq "--continue") { $continued = $true }
    }
    $shared = $env:CLAUDE_AS_SHARED
    if (-not $shared) { $shared = Join-Path $HOME ".claude" }
    if (-not $id -and $continued) {
        $key = (Get-Location).ProviderPath -replace '[^A-Za-z0-9]', '-'
        $newest = Get-ChildItem -LiteralPath (Join-Path $shared "projects/$key") -Filter *.jsonl -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
        if ($newest) { $id = $newest.BaseName }
    }
    return $id
}

# The name Remote Control should keep for the session the arguments resume,
# as claude-as --rc-name gives it: resumed, a session gets a made-up name
# (anthropics/claude-code#59960) unless --remote-control names it. Nothing
# for --print, a fork, a Remote Control choice already made, or when Remote
# Control does not start on its own.
function Get-ClaudeRemoteControlName([object[]]$Arguments, [string]$ConfigDir) {
    $given = $null
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $arg = [string]$Arguments[$i]
        if (@("-p", "--print", "--fork-session", "--remote-control") -ccontains $arg -or
            $arg.StartsWith("--remote-control=")) { return $null }
        if ($arg.StartsWith("--name=")) { $given = $arg.Substring(7) }
        elseif (($arg -ceq "-n" -or $arg -ceq "--name") -and $i + 1 -lt $Arguments.Count) { $given = [string]$Arguments[$i + 1] }
    }
    $home_ = $ConfigDir
    if (-not $home_) { $home_ = $env:CLAUDE_CONFIG_DIR }
    if (-not $home_) { $home_ = Join-Path $HOME ".claude" }
    if (-not (Test-ClaudeRemoteControlAtStartup $home_)) { return $null }
    $id = Get-ClaudeResumedId $Arguments
    if ($id -and $id -notmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') {
        # A session name ends in its id's first 8 characters (session-name.sh).
        $state = $env:XDG_STATE_HOME
        if (-not $state) { $state = Join-Path $HOME ".local/state" }
        $ledger = Join-Path $state "claude-as/sessions"
        $full = @()
        if ($id -match '-([0-9a-f]{8})$' -and (Test-Path -LiteralPath $ledger)) {
            $short = $Matches[1]
            $full = @([System.IO.File]::ReadAllLines($ledger) | ForEach-Object { ($_ -split "`t")[0] } |
                Where-Object { $_.StartsWith($short) } | Sort-Object -Unique)
        }
        $id = if ($full.Count -eq 1) { $full[0] } else { $null }
    }
    if (-not $id) { return $null }
    $title = $given
    if (-not $title) {
        $shared = $env:CLAUDE_AS_SHARED
        if (-not $shared) { $shared = Join-Path $HOME ".claude" }
        $files = Get-ChildItem -Path (Join-Path $shared "projects/*/$id.jsonl") -File -ErrorAction SilentlyContinue
        foreach ($file in $files) {
            $line = Select-String -LiteralPath $file.FullName -SimpleMatch '"type":"custom-title"' | Select-Object -Last 1
            if ($line) {
                try { $title = ($line.Line | ConvertFrom-Json).customTitle } catch { $title = $null }
            }
        }
    }
    if (-not $title -or $title.StartsWith("-") -or $title.Contains("`n")) { return $null }
    return $title
}

# Whether a session started in the home connects Remote Control on its own:
# managed settings win, a project's own settings may only turn it off.
function Test-ClaudeRemoteControlAtStartup([string]$ConfigDir) {
    function Read-RemoteControl([string]$Path) {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
        try { return (Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json).remoteControlAtStartup } catch { return $null }
    }
    $on = (Read-RemoteControl (Join-Path $ConfigDir "settings.json")) -eq $true
    foreach ($file in @(".claude/settings.json", ".claude/settings.local.json")) {
        if ((Read-RemoteControl $file) -eq $false) { $on = $false }
    }
    $managed = @("/etc/claude-code/managed-settings.json", "/Library/Application Support/ClaudeCode/managed-settings.json")
    if ($env:ProgramFiles) { $managed += Join-Path $env:ProgramFiles "ClaudeCode/managed-settings.json" }
    foreach ($file in $managed) {
        $value = Read-RemoteControl $file
        if ($value -eq $true) { $on = $true }
        elseif ($value -eq $false) { $on = $false }
    }
    return $on
}

# The machine's short name, as session-name.sh and claude-as --host-alias
# read it: CLAUDE_HOST_ALIAS, else host_alias= in the statusline files (the
# last one set wins), else the hostname up to its first "." or "-".
function Get-ClaudeHostAlias([string]$ConfigDir) {
    $dir = $ConfigDir
    if (-not $dir) { $dir = $env:CLAUDE_CONFIG_DIR }
    if (-not $dir) { $dir = Join-Path $HOME ".claude" }
    if (Test-Path Env:CLAUDE_HOST_ALIAS) {
        $alias = $env:CLAUDE_HOST_ALIAS
    }
    else {
        $alias = $null
        $files = @(Join-Path $dir "statusline.conf")
        $files += @(Get-ChildItem -Path (Join-Path $dir "statusline.d/*.conf") -File -ErrorAction SilentlyContinue |
            Sort-Object Name | ForEach-Object { $_.FullName })
        $files += Join-Path $dir "statusline.local.conf"
        foreach ($file in $files) {
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
            foreach ($line in [System.IO.File]::ReadAllLines($file)) {
                $key, $value = $line -split "=", 2
                if (($key -replace '\s', '') -ceq "host_alias") { $alias = $value -replace '\s', '' }
            }
        }
        if (-not $alias) {
            $alias = ([System.Net.Dns]::GetHostName() -split '\.')[0]
            $alias = ($alias -split '-')[0]
        }
    }
    if ($alias -ceq "off") { return $null }
    # As session-name.sh's slug: cut at a word boundary, then at 12.
    $alias = ($alias.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    while ($alias.Length -gt 12 -and $alias.Contains("-")) { $alias = $alias.Substring(0, $alias.LastIndexOf("-")) }
    if ($alias.Length -gt 12) { $alias = $alias.Substring(0, 12) }
    return $alias
}

# clp: the same through claude-proxy; CLAUDE_PROXY_MODEL picks the model.
# clp is also a built-in alias of Clear-ItemProperty, and aliases win over
# functions, so the alias goes first.
Remove-Item -Path Alias:clp -Force -ErrorAction SilentlyContinue
function clp {
    $model = $env:CLAUDE_PROXY_MODEL
    if (-not $model) { $model = "gpt-6.1-sol(high)" }
    $rest = @($args)
    if ($rest.Count -gt 0 -and @("-a", "--yolo", "--unsafe", "--bypass", "-adskp") -ccontains [string]$rest[0]) {
        $rest = @($rest | Select-Object -Skip 1)
    }
    $mode = Get-ClaudeLaunchMode $rest
    $proxy = Join-Path (Join-Path (Join-Path $HOME ".local") "bin") "claude-proxy.ps1"
    if (-not (Test-Path -LiteralPath $proxy)) { $proxy = "claude-proxy" }
    # Quoted: a bare -- is consumed by PowerShell instead of reaching claude-proxy.
    & $proxy --no-validate -m $model '--' $mode @rest
}
# claude-code-config: end claude launch shortcuts
'@
}

function Update-ClaudeShortcut {
    <#
    .SYNOPSIS
    Write the claude / clp shortcuts into a PowerShell profile, between markers.
    Port of configure_claude_shortcuts from lib/setup/settings.sh.
    #>
    param([string]$ProfilePath)

    if (-not $ProfilePath) {
        Write-Status "  ! No PowerShell profile path in this host; shortcuts skipped" -Color Yellow
        return
    }

    $dir = Split-Path -Parent $ProfilePath
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    # Latin-1 maps every byte to one char, so the user's lines round-trip byte
    # for byte whatever their encoding; only the ASCII block is edited.
    $latin1 = [System.Text.Encoding]::GetEncoding(28591)
    $full = Get-FullPath $ProfilePath
    $text = ""
    if (Test-Path -LiteralPath $full -PathType Leaf) {
        $text = [System.IO.File]::ReadAllText($full, $latin1)
    }
    $newline = "`n"
    if ($text.Contains("`r`n")) { $newline = "`r`n" }

    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($piece in [regex]::Split($text, '(?<=\n)')) {
        if ($piece -ne "") { $lines.Add($piece) }
    }
    $begin = -1
    $end = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $bare = $lines[$i].TrimEnd("`r", "`n")
        if ($begin -lt 0 -and $bare -eq $script:ShortcutBeginMarker) { $begin = $i }
        elseif ($begin -ge 0 -and $bare -eq $script:ShortcutEndMarker) {
            $end = $i
            break
        }
    }

    if ($begin -ge 0) {
        # A begin marker with no end marker (a hand edit, a partial paste)
        # would make the removal run to the end of the user's profile.
        if ($end -lt 0) {
            $backup = "${ProfilePath}.claude-code-config.bak"
            Copy-Item -LiteralPath $full -Destination $backup -Force
            Write-Status "  ! ${ProfilePath} has the shortcuts begin marker but no end marker." -Color Yellow
            Write-Status "    Refusing to rewrite it -- that would delete everything after the marker." -Color Yellow
            Write-Status "    Backup: ${backup}" -Color DarkGray
            Write-Status "    Remove the stale block by hand, then re-run setup." -Color DarkGray
            return
        }
        $start = $begin
        # The blank line written before the block goes with it, or every run adds one.
        if ($start -gt 0 -and $lines[$start - 1].Trim() -eq "") { $start-- }
        $lines.RemoveRange($start, $end - $start + 1)
        $text = $lines -join ""
    }

    if ($text.Length -gt 0 -and -not $text.EndsWith("`n")) { $text += $newline }
    $block = (Get-ClaudeShortcutBlock) -replace "`r?`n", $newline
    $text += $newline + $block + $newline

    # WriteAllText writes through a symlinked profile instead of replacing it.
    [System.IO.File]::WriteAllText($full, $text, $latin1)
    Write-Status "  + claude / clp shortcuts configured in ${ProfilePath}" -Color Green
}

function Get-UpdatedUserPath {
    <#
    .SYNOPSIS
    The user PATH with a directory prepended, or $null if already present.
    #>
    param(
        [string]$CurrentPath,
        [string]$Directory,
        [string]$Separator = [string][System.IO.Path]::PathSeparator
    )

    $entries = @($CurrentPath -split [regex]::Escape($Separator) | Where-Object { $_ })
    foreach ($entry in $entries) {
        if (Test-SamePath $entry $Directory) { return $null }
    }
    if ($entries.Count -eq 0) { return $Directory }
    return "${Directory}${Separator}${CurrentPath}"
}

function Update-ProxyPath {
    <#
    .SYNOPSIS
    Add bin/ directory to user PATH environment variable.
    #>
    $binDir = Join-Path $script:RepoDir "bin"

    # A persistent user PATH is a Windows registry setting; .NET ignores it
    # elsewhere, where setup.sh edits the shell profile instead.
    if (-not (Test-WindowsHost)) {
        Write-Status "  - User PATH is Windows-only; on this platform run setup.sh for shell shortcuts" -Color DarkGray
        return
    }

    $currentPath = [Environment]::GetEnvironmentVariable("PATH", "User")
    $newPath = Get-UpdatedUserPath -CurrentPath $currentPath -Directory $binDir

    if ($null -eq $newPath) {
        Write-Status "  + Proxy launcher PATH already configured" -Color Green
    }
    else {
        Write-Status "  Adding ${binDir} to user PATH..."
        [Environment]::SetEnvironmentVariable("PATH", $newPath, "User")
        Write-Status "  + Proxy launcher PATH added to user environment" -Color Green
        Write-Status ""
        Write-Status "  Open a new terminal, then run:" -Color Yellow
        Write-Status "    claude-proxy --help"
    }
}
