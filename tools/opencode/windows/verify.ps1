#requires -Version 5.1
<#
.SYNOPSIS
Read-only verification for the native Windows OpenCode V2 harness.

.DESCRIPTION
Verifies the installed config and static payload files, then inspects effective
OpenCode configuration, agents, models, and MCP status through the CLI. It does
not write config files or require elevation.

  powershell -NoProfile -ExecutionPolicy Bypass -File tools\opencode\windows\verify.ps1
  pwsh -NoProfile -File tools\opencode\windows\verify.ps1

Use -SkipMcp to skip the live `opencode mcp list` check.
#>
[CmdletBinding()]
param(
    [string]$OpenCode = "opencode",
    [switch]$SkipMcp
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$script:PassCount = 0
$script:FailCount = 0
$script:WarnCount = 0
$script:IsWindowsOS = ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT)
$script:ConfigDir = ""
$script:HomeDir = ""

function Add-Pass {
    param([string]$Message)
    $script:PassCount = $script:PassCount + 1
    Write-Host ("PASS " + $Message)
}

function Add-Fail {
    param([string]$Message)
    $script:FailCount = $script:FailCount + 1
    Write-Host ("FAIL " + $Message)
}

function Add-Warn {
    param([string]$Message)
    $script:WarnCount = $script:WarnCount + 1
    Write-Host ("WARN " + $Message)
}

function Complete-Verification {
    Write-Host ""
    Write-Host ("Result: " + $script:PassCount + " passed, " + $script:FailCount + " failed, " + $script:WarnCount + " warnings")
    if ($script:FailCount -gt 0) {
        exit 1
    }
    exit 0
}

function Get-Prop {
    param(
        $InputObject,
        [string]$Name,
        $Default = $null
    )
    if ($null -eq $InputObject) { return $Default }
    if ($InputObject -is [System.Collections.IDictionary]) {
        if ($InputObject.Contains($Name)) { return $InputObject[$Name] }
        return $Default
    }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    if ($null -eq $property.Value) { return $Default }
    return $property.Value
}

function Get-ArrayProp {
    param($InputObject, [string]$Name)
    $value = Get-Prop -InputObject $InputObject -Name $Name
    if ($null -eq $value) { return }
    foreach ($item in @($value)) { Write-Output $item }
}

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message,
        [string]$Detail = ""
    )
    if ($Condition) {
        Add-Pass $Message
    } elseif ([string]::IsNullOrEmpty($Detail)) {
        Add-Fail $Message
    } else {
        Add-Fail ($Message + " (" + $Detail + ")")
    }
}

function Assert-Equal {
    param($Actual, $Expected, [string]$Message)
    $displayActual = if ($null -eq $Actual) { "<null>" } else { [string]$Actual }
    $displayExpected = if ($null -eq $Expected) { "<null>" } else { [string]$Expected }
    if ($Actual -eq $Expected) {
        Add-Pass ($Message + " = " + $displayActual)
    } else {
        Add-Fail ($Message + " expected '" + $displayExpected + "', got '" + $displayActual + "'")
    }
}

function Assert-File {
    param([string]$Path, [string]$Label)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Add-Fail ($Label + " is missing: " + $Path)
        return
    }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -gt 0) {
        Add-Pass ($Label + " is installed")
    } else {
        Add-Fail ($Label + " is empty: " + $Path)
    }
}

function Remove-Ansi {
    param([string]$Text)
    if ($null -eq $Text) { return "" }
    $esc = [string][char]27
    return [regex]::Replace($Text, $esc + '\[[0-9;?]*[A-Za-z]', '')
}

function Normalize-Path {
    param([string]$Path)
    if ([string]::IsNullOrEmpty($Path)) { return "" }
    return ($Path.Trim() -replace '\\', '/').TrimEnd('/').ToLowerInvariant()
}

function Invoke-OpenCode {
    param(
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [switch]$MergeStderr
    )
    $old = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $exitCode = 127
    $raw = @()
    try {
        if ($MergeStderr) {
            $raw = @(& $OpenCode @Arguments 2>&1)
        } else {
            $raw = @(& $OpenCode @Arguments)
        }
        $exitCode = $LASTEXITCODE
    } catch {
        $raw = @($_.Exception.Message)
        $exitCode = 127
    } finally {
        $ErrorActionPreference = $old
    }
    $lines = @()
    foreach ($item in @($raw)) {
        if ($null -eq $item) {
            $lines += ""
        } else {
            $lines += $item.ToString()
        }
    }
    return [pscustomobject]@{
        Output   = (($lines -join "`n").TrimEnd())
        ExitCode = $exitCode
    }
}

function Test-Wildcard {
    param(
        [string]$InputText,
        [string]$Pattern,
        [bool]$IgnoreCase = $script:IsWindowsOS
    )
    $normalizedInput = $InputText.Replace('\', '/')
    $normalizedPattern = $Pattern.Replace('\', '/')
    $builder = New-Object System.Text.StringBuilder
    foreach ($ch in $normalizedPattern.ToCharArray()) {
        if ($ch -eq '*') {
            [void]$builder.Append('.*')
        } elseif ($ch -eq '?') {
            [void]$builder.Append('.')
        } elseif ('\.+^$(){}|[]'.IndexOf($ch) -ge 0) {
            [void]$builder.Append('\')
            [void]$builder.Append($ch)
        } else {
            [void]$builder.Append($ch)
        }
    }
    $regexText = $builder.ToString()
    if ($regexText.EndsWith(" .*")) {
        $regexText = $regexText.Substring(0, $regexText.Length - 3) + "( .*)?"
    }
    $options = [System.Text.RegularExpressions.RegexOptions]::Singleline
    if ($IgnoreCase) {
        $options = [System.Text.RegularExpressions.RegexOptions](([int]$options) -bor ([int][System.Text.RegularExpressions.RegexOptions]::IgnoreCase))
    }
    return [regex]::IsMatch($normalizedInput, ('^' + $regexText + '$'), $options)
}

function Get-PolicyEffect {
    param(
        $Rules,
        [string]$Action,
        [string]$Resource
    )
    $matched = $null
    foreach ($rule in @($Rules)) {
        if ($null -eq $rule) { continue }
        $ruleAction = [string](Get-Prop -InputObject $rule -Name "action")
        if (-not (Test-Wildcard -InputText $Action -Pattern $ruleAction -IgnoreCase $script:IsWindowsOS)) { continue }
        $ruleResource = [string](Get-Prop -InputObject $rule -Name "resource")
        if (Test-Wildcard -InputText $Resource -Pattern $ruleResource -IgnoreCase $script:IsWindowsOS) {
            $matched = $rule
        }
    }
    if ($null -eq $matched) { return $null }
    return [string](Get-Prop -InputObject $matched -Name "effect")
}

function Get-EffectiveEffect {
    param(
        $Rules,
        [string]$Action,
        [string]$Resource
    )
    $effect = Get-PolicyEffect -Rules $Rules -Action $Action -Resource $Resource
    if ($null -eq $effect) { return "ask" }
    return $effect
}

function Assert-Effect {
    param(
        $Rules,
        [string]$Action,
        [string]$Resource,
        [string]$Expected,
        [string]$Label,
        [switch]$Policy
    )
    if ($Policy) {
        $actual = Get-PolicyEffect -Rules $Rules -Action $Action -Resource $Resource
        if ($null -eq $actual) { $actual = "none" }
    } else {
        $actual = Get-EffectiveEffect -Rules $Rules -Action $Action -Resource $Resource
    }
    if ($actual -eq $Expected) {
        Add-Pass ($Label + " -> " + $Expected)
    } else {
        Add-Fail ($Label + " expected " + $Expected + " but got " + $actual + " [" + $Action + ": " + $Resource + "]")
    }
}

function Assert-CommandEffect {
    param(
        $Agent,
        [string]$Action,
        [string]$Resource,
        [string]$Expected,
        [string]$Label
    )
    if ($null -eq $Agent) {
        Add-Fail ($Label + ": agent is missing")
        return
    }
    $rules = @(Get-ArrayProp -InputObject $Agent -Name "permissions")
    $actual = Get-EffectiveEffect -Rules $rules -Action $Action -Resource $Resource
    if ($actual -eq $Expected) {
        Add-Pass ($Label + " -> " + $Expected)
    } else {
        Add-Fail ($Label + " expected " + $Expected + " but got " + $actual + " [" + $Action + ": " + $Resource + "]")
    }
}

function Get-Agent {
    param($Agents, [string]$Id)
    foreach ($agent in @($Agents)) {
        if ((Get-Prop -InputObject $agent -Name "id") -eq $Id) { return $agent }
    }
    return $null
}

function Assert-HardDeniesLast {
    param($Rules, [string]$Action, [string]$Label)
    $actionRules = @($Rules | Where-Object { (Get-Prop -InputObject $_ -Name "action") -eq $Action })
    $firstDeny = -1
    for ($i = 0; $i -lt $actionRules.Count; $i++) {
        if ((Get-Prop -InputObject $actionRules[$i] -Name "effect") -eq "deny") {
            $firstDeny = $i
            break
        }
    }
    if ($firstDeny -lt 0) {
        Add-Fail ($Label + ": no deny rules found")
        return
    }
    $bad = @()
    for ($i = $firstDeny; $i -lt $actionRules.Count; $i++) {
        if ((Get-Prop -InputObject $actionRules[$i] -Name "effect") -ne "deny") {
            $bad += [string](Get-Prop -InputObject $actionRules[$i] -Name "resource")
        }
    }
    if ($bad.Count -eq 0) {
        Add-Pass ($Label + ": hard denies are last")
    } else {
        Add-Fail ($Label + ": non-deny rules after hard denies: " + ($bad -join ", "))
    }
}

function Assert-SecretDenyPair {
    param($Rules, [string]$Resource)
    $readOk = $false
    $editOk = $false
    foreach ($rule in @($Rules)) {
        $ruleAction = [string](Get-Prop -InputObject $rule -Name "action")
        $ruleResource = [string](Get-Prop -InputObject $rule -Name "resource")
        $ruleEffect = [string](Get-Prop -InputObject $rule -Name "effect")
        if ($ruleResource -ne $Resource) { continue }
        if ($ruleAction -eq "read" -and $ruleEffect -eq "deny") { $readOk = $true }
        if ($ruleAction -eq "edit" -and $ruleEffect -eq "deny") { $editOk = $true }
    }
    Assert-True ($readOk -and $editOk) ("secret read/edit denies exist for " + $Resource)
}

Write-Host "OpenCode Windows harness verification"

$commandInfo = Get-Command -Name $OpenCode -ErrorAction SilentlyContinue
if ($null -eq $commandInfo) {
    Add-Fail ("opencode command not found: " + $OpenCode)
    Complete-Verification
}
$commandDisplay = [string](Get-Prop -InputObject $commandInfo -Name "Source")
if ([string]::IsNullOrEmpty($commandDisplay)) {
    $commandDisplay = [string](Get-Prop -InputObject $commandInfo -Name "Name")
}
Add-Pass ("resolved command: " + $commandDisplay)

$versionResult = Invoke-OpenCode -Arguments @("--version") -MergeStderr
$versionText = Remove-Ansi -Text $versionResult.Output
if ($versionResult.ExitCode -ne 0) {
    Add-Fail ("opencode --version failed with exit code " + $versionResult.ExitCode + ": " + $versionText)
} else {
    $versionLines = @($versionText -split "`r?`n" | Where-Object { $_.Trim() -ne "" })
    $firstLine = if ($versionLines.Count -gt 0) { $versionLines[0].Trim() } else { "" }
    if ($firstLine -match '(?i)\bv?(\d+)\.\d+') {
        $major = [int]$Matches[1]
        if ($major -eq 2) {
            Add-Pass ("OpenCode V2 detected: " + $firstLine)
        } else {
            Add-Fail ("OpenCode V2 required; found: " + $firstLine)
        }
    } else {
        Add-Fail ("could not parse OpenCode version: " + $firstLine)
    }
}

$pathsResult = Invoke-OpenCode -Arguments @("debug", "paths") -MergeStderr
$pathsText = Remove-Ansi -Text $pathsResult.Output
if ($pathsResult.ExitCode -ne 0) {
    Add-Fail ("opencode debug paths failed with exit code " + $pathsResult.ExitCode + ": " + $pathsText)
} else {
    $configMatch = [regex]::Match($pathsText, '(?im)^\s*config\s+(.+?)\s*$')
    $homeMatch = [regex]::Match($pathsText, '(?im)^\s*home\s+(.+?)\s*$')
    if ($configMatch.Success) {
        $script:ConfigDir = $configMatch.Groups[1].Value.Trim()
        Add-Pass ("config directory: " + $script:ConfigDir)
    } else {
        Add-Fail "opencode debug paths did not report a config path"
    }
    if ($homeMatch.Success) {
        $script:HomeDir = $homeMatch.Groups[1].Value.Trim()
        Add-Pass ("home directory: " + $script:HomeDir)
    } else {
        $script:HomeDir = [Environment]::GetFolderPath("UserProfile")
        Add-Warn ("opencode debug paths did not report home; using " + $script:HomeDir)
    }
}

if ([string]::IsNullOrEmpty($script:ConfigDir)) {
    Complete-Verification
}

$configFile = Join-Path $script:ConfigDir "opencode.jsonc"
Assert-File -Path $configFile -Label "opencode.jsonc"

$conflictFile = Join-Path $script:ConfigDir "opencode.json"
if (Test-Path -LiteralPath $conflictFile) {
    Add-Fail ("conflicting opencode.json exists; back it up and remove it: " + $conflictFile)
} else {
    Add-Pass "no conflicting opencode.json in the config directory"
}

$agentsMdPath = Join-Path $script:ConfigDir "AGENTS.md"
if (Test-Path -LiteralPath $agentsMdPath -PathType Leaf) {
    $agentsContent = Get-Content -LiteralPath $agentsMdPath -Raw
    if ($null -eq $agentsContent) { $agentsContent = "" }
    Add-Pass "AGENTS.md is installed"
    foreach ($heading in @("# OpenCode working agreement", "## Model policy", "## Git policy", "## Safety")) {
        if ($agentsContent.Contains($heading)) {
            Add-Pass ("AGENTS.md contains " + $heading)
        } else {
            Add-Fail ("AGENTS.md is missing section: " + $heading)
        }
    }
} else {
    Add-Fail ("AGENTS.md is missing: " + $agentsMdPath)
}

$expectedAgents = @("architect", "implementer", "orchestrator", "reviewer", "tester")
$expectedCommands = @("deliver", "investigate", "review", "test")
$expectedSkills = @("medium-article", "pr-review", "repo-investigation", "test-strategy")

$agentsDir = Join-Path $script:ConfigDir "agents"
foreach ($name in $expectedAgents) {
    Assert-File -Path (Join-Path $agentsDir ($name + ".md")) -Label ("agent " + $name)
}
$commandsDir = Join-Path $script:ConfigDir "commands"
foreach ($name in $expectedCommands) {
    Assert-File -Path (Join-Path $commandsDir ($name + ".md")) -Label ("command " + $name)
}
$skillsDir = Join-Path $script:ConfigDir "skills"
foreach ($name in $expectedSkills) {
    $skillDir = Join-Path $skillsDir $name
    Assert-File -Path (Join-Path $skillDir "SKILL.md") -Label ("skill " + $name)
}

$payloadDir = Join-Path (Split-Path -Parent $PSScriptRoot) "payload"
if (Test-Path -LiteralPath $payloadDir -PathType Container) {
    $payloadChecks = @()
    foreach ($name in $expectedAgents) {
        $payloadChecks += [pscustomobject]@{
            Label  = "agents/" + $name + ".md"
            Source = (Join-Path (Join-Path $payloadDir "agents") ($name + ".md"))
            Dest   = (Join-Path $agentsDir ($name + ".md"))
        }
    }
    foreach ($name in $expectedCommands) {
        $payloadChecks += [pscustomobject]@{
            Label  = "commands/" + $name + ".md"
            Source = (Join-Path (Join-Path $payloadDir "commands") ($name + ".md"))
            Dest   = (Join-Path $commandsDir ($name + ".md"))
        }
    }
    foreach ($name in $expectedSkills) {
        $payloadChecks += [pscustomobject]@{
            Label  = "skills/" + $name + "/SKILL.md"
            Source = (Join-Path (Join-Path (Join-Path $payloadDir "skills") $name) "SKILL.md")
            Dest   = (Join-Path (Join-Path $skillsDir $name) "SKILL.md")
        }
    }
    $mismatch = 0
    foreach ($check in $payloadChecks) {
        if ((Test-Path -LiteralPath $check.Source -PathType Leaf) -and (Test-Path -LiteralPath $check.Dest -PathType Leaf)) {
            $sourceHash = (Get-FileHash -LiteralPath $check.Source -Algorithm SHA256).Hash
            $destHash = (Get-FileHash -LiteralPath $check.Dest -Algorithm SHA256).Hash
            if ($sourceHash -ne $destHash) {
                $mismatch = $mismatch + 1
                Add-Fail ("installed file differs from payload: " + $check.Label)
            }
        } else {
            $mismatch = $mismatch + 1
            Add-Fail ("cannot compare payload file: " + $check.Label)
        }
    }
    if ($mismatch -eq 0) {
        Add-Pass ("installed static files match repository payload (" + $payloadChecks.Count + " files)")
    }
} else {
    Add-Warn ("repository payload folder not found; skipped static file hash comparison: " + $payloadDir)
}

$configResult = Invoke-OpenCode -Arguments @("debug", "config", "--standalone")
$managedInfo = $null
if ($configResult.ExitCode -ne 0) {
    Add-Fail ("opencode debug config --standalone failed with exit code " + $configResult.ExitCode)
} else {
    $parsedConfig = $null
    try {
        $parsedConfig = $configResult.Output | ConvertFrom-Json
        $documents = @()
        if ($null -ne $parsedConfig) { $documents = @($parsedConfig | Where-Object { (Get-Prop -InputObject $_ -Name "type") -eq "document" }) }
        $normalizedConfigPath = Normalize-Path -Path $configFile
        foreach ($document in $documents) {
            $documentPath = Normalize-Path -Path ([string](Get-Prop -InputObject $document -Name "path"))
            if ($documentPath -eq $normalizedConfigPath) {
                $managedInfo = Get-Prop -InputObject $document -Name "info"
                break
            }
        }
        if ($null -eq $managedInfo) {
            Add-Fail ("opencode debug config did not load " + $configFile)
        } else {
            Add-Pass ("opencode debug config loaded " + $configFile)
        }
    } catch {
        Add-Fail ("opencode debug config --standalone returned invalid JSON: " + $_.Exception.Message)
    }
}

if ($null -ne $managedInfo) {
    $shellSetting = Get-Prop -InputObject $managedInfo -Name "shell"
    if ($null -eq $shellSetting -or [string]::IsNullOrEmpty([string]$shellSetting)) {
        Add-Pass "shell is auto-selected (pwsh, powershell, Git Bash, then cmd.exe)"
    } else {
        Add-Pass ("shell is explicitly configured as: " + [string]$shellSetting)
    }

    $rootModel = Get-Prop -InputObject $managedInfo -Name "model"
    Assert-Equal (Get-Prop -InputObject $rootModel -Name "providerID") "opencode" "root model provider"
    Assert-Equal (Get-Prop -InputObject $rootModel -Name "model") "deepseek-v4.1-flash-free" "root model id"
    Assert-Equal (Get-Prop -InputObject $rootModel -Name "variant") $null "root model has no variant"

    Assert-Equal (Get-Prop -InputObject $managedInfo -Name "default_agent") "build" "default_agent"
    Assert-Equal (Get-Prop -InputObject $managedInfo -Name "share") "disabled" "share"
    Assert-Equal (Get-Prop -InputObject $managedInfo -Name "update") "notify" "update"
    $worktree = Get-Prop -InputObject $managedInfo -Name "worktree"
    Assert-Equal (Get-Prop -InputObject $worktree -Name "directory") "~/.local/share/opencode/worktrees" "worktree.directory"
    Assert-Equal (Get-Prop -InputObject $managedInfo -Name "formatter") $true "formatter"
    Assert-Equal (Get-Prop -InputObject $managedInfo -Name "lsp") $false "lsp"

    $toolOutput = Get-Prop -InputObject $managedInfo -Name "tool_output"
    Assert-Equal (Get-Prop -InputObject $toolOutput -Name "max_lines") 1200 "tool_output.max_lines"
    Assert-Equal (Get-Prop -InputObject $toolOutput -Name "max_bytes") 32768 "tool_output.max_bytes"

    $compaction = Get-Prop -InputObject $managedInfo -Name "compaction"
    Assert-Equal (Get-Prop -InputObject $compaction -Name "auto") $true "compaction.auto"
    Assert-Equal (Get-Prop -InputObject $compaction -Name "background") $true "compaction.background"
    $compactionKeep = Get-Prop -InputObject $compaction -Name "keep"
    Assert-Equal (Get-Prop -InputObject $compactionKeep -Name "tokens") 20000 "compaction.keep.tokens"
    Assert-Equal (Get-Prop -InputObject $compaction -Name "buffer") "20%" "compaction.buffer"

    $experimental = Get-Prop -InputObject $managedInfo -Name "experimental"
    Assert-Equal (Get-Prop -InputObject $experimental -Name "todo") $true "experimental.todo"
    Assert-Equal (Get-Prop -InputObject $experimental -Name "subagent_depth") 1 "experimental.subagent_depth"

    $mcp = Get-Prop -InputObject $managedInfo -Name "mcp"
    $mcpServers = Get-Prop -InputObject $mcp -Name "servers"
    $context7 = Get-Prop -InputObject $mcpServers -Name "context7"
    Assert-Equal (Get-Prop -InputObject $context7 -Name "type") "remote" "context7 MCP type"
    Assert-Equal (Get-Prop -InputObject $context7 -Name "url") "https://mcp.context7.com/mcp" "context7 MCP url"
    $serverNames = @()
    if ($null -ne $mcpServers) {
        $serverNames = @($mcpServers.PSObject.Properties | ForEach-Object { $_.Name })
    }
    Assert-True (($serverNames.Count -eq 1) -and ($serverNames[0] -eq "context7")) "context7 is the only configured MCP server"

    $policies = @(Get-ArrayProp -InputObject $managedInfo -Name "policies")
    Assert-True ($policies.Count -gt 0) "policies are configured"
    $providerRules = @($policies | Where-Object { (Get-Prop -InputObject $_ -Name "action") -eq "provider.use" })
    if ($providerRules.Count -eq 0) {
        Add-Fail "no provider.use policy rules found"
    } else {
        Assert-Equal (Get-Prop -InputObject $providerRules[0] -Name "resource") "*" "first provider policy resource"
        Assert-Equal (Get-Prop -InputObject $providerRules[0] -Name "effect") "deny" "first provider policy effect"
        $allowedResources = @($providerRules | Where-Object {
            (Get-Prop -InputObject $_ -Name "resource") -ne "*" -and (Get-Prop -InputObject $_ -Name "effect") -eq "allow"
        } | ForEach-Object { [string](Get-Prop -InputObject $_ -Name "resource") })
        $actualAllowed = (@($allowedResources | Sort-Object) -join " ")
        $expectedAllowed = (@(@("opencode", "ollama") | Sort-Object) -join " ")
        Assert-Equal $actualAllowed $expectedAllowed "free-tier provider allowlist"
        $wildcardAllows = @($providerRules | Where-Object {
            (Get-Prop -InputObject $_ -Name "resource") -eq "*" -and (Get-Prop -InputObject $_ -Name "effect") -eq "allow"
        })
        Assert-True ($wildcardAllows.Count -eq 0) "no wildcard provider allow rule"
        $providerIndices = @()
        for ($i = 0; $i -lt $policies.Count; $i++) {
            if ((Get-Prop -InputObject $policies[$i] -Name "action") -eq "provider.use") { $providerIndices += $i }
        }
        $contiguous = ($providerIndices.Count -eq $providerRules.Count) -and
            ($providerIndices[0] -eq 0) -and
            ($providerIndices[$providerIndices.Count - 1] -eq ($providerIndices.Count - 1))
        Assert-True $contiguous "provider policies are contiguous at the start of policies"
        Assert-Effect -Rules $policies -Action "provider.use" -Resource "opencode" -Expected "allow" -Label "provider policy allows opencode" -Policy
        Assert-Effect -Rules $policies -Action "provider.use" -Resource "ollama" -Expected "allow" -Label "provider policy allows ollama" -Policy
        Assert-Effect -Rules $policies -Action "provider.use" -Resource "anthropic" -Expected "deny" -Label "provider policy denies anthropic" -Policy
    }

    $toolRules = @($policies | Where-Object { (Get-Prop -InputObject $_ -Name "action") -eq "tool.use" })
    Assert-True ($toolRules.Count -gt 0) "policy tool.use rules exist"
    $nonDenyToolRules = @($toolRules | Where-Object { (Get-Prop -InputObject $_ -Name "effect") -ne "deny" })
    Assert-True ($nonDenyToolRules.Count -eq 0) "all policy tool.use rules are hard denies"
    if ($policies.Count -gt 0) {
        $lastPolicy = $policies[$policies.Count - 1]
        Assert-Equal (Get-Prop -InputObject $lastPolicy -Name "action") "tool.use" "last policy is tool.use"
        Assert-Equal (Get-Prop -InputObject $lastPolicy -Name "effect") "deny" "last policy is a deny"
    }

    $policyDeniedCommands = @(
        'Remove-Item -Recurse -Force C:\tmp\victim',
        'Remove-Item C:\tmp\victim -Recurse',
        '& Remove-Item -Recurse -Force C:\tmp\victim',
        'Microsoft.PowerShell.Management\Remove-Item -Recurse C:\tmp\victim',
        'rd /s /q C:\tmp\victim',
        'del /q /s C:\tmp\victim',
        'cmd /c rd /s /q C:\tmp\victim',
        'cmd /k rd /s /q C:\tmp\victim',
        'cmd.exe /c del /s /q C:\tmp\victim',
        'powershell -Command "Remove-Item -Recurse -Force C:\tmp\victim"',
        'Format-Volume -DriveLetter D',
        '& Format-Volume -DriveLetter D',
        'Clear-Disk -Number 1 -RemoveData',
        'Stop-Computer -Force',
        '& Stop-Computer -Force',
        'Restart-Computer -Force',
        'shutdown /s /t 0',
        'Start-Process pwsh -Verb RunAs',
        'Start-Process -FilePath pwsh -Verb "RunAs"',
        'runas /user:Administrator cmd',
        '[System.IO.Directory]::Delete("C:\tmp\victim", $true)',
        'bcdedit /deletevalue {current}',
        'schtasks /create /tn evil /tr calc.exe',
        'sc delete SomeService',
        'cmd /c sc delete SomeService',
        'git push --force origin main',
        'git reset --hard HEAD',
        'git push origin +main',
        'rm -rf C:\tmp\victim',
        'make down'
    )
    foreach ($command in $policyDeniedCommands) {
        Assert-Effect -Rules $policies -Action "tool.use" -Resource ("shell:" + $command) -Expected "deny" -Label ("tool policy denies " + $command) -Policy
    }

    $policyCleanCommands = @(
        'Get-ChildItem -Recurse .',
        'Remove-Item C:\tmp\file.txt',
        'Start-Process notepad.exe',
        'Set-ExecutionPolicy RemoteSigned -Scope Process',
        'git push origin main',
        'bcdedit /enum',
        'schtasks /query',
        'cmd /c schtasks /query'
    )
    foreach ($command in $policyCleanCommands) {
        Assert-Effect -Rules $policies -Action "tool.use" -Resource ("shell:" + $command) -Expected "none" -Label ("tool policy leaves command to permissions: " + $command) -Policy
    }

    $permissions = @(Get-ArrayProp -InputObject $managedInfo -Name "permissions")
    Assert-True ($permissions.Count -gt 0) "permissions are configured"
    Assert-HardDeniesLast -Rules $permissions -Action "shell" -Label "permissions shell"
    Assert-HardDeniesLast -Rules $permissions -Action "read" -Label "permissions read"
    Assert-HardDeniesLast -Rules $permissions -Action "edit" -Label "permissions edit"
    Assert-HardDeniesLast -Rules $permissions -Action "external_directory" -Label "permissions external_directory"

    $policyShellDenies = @($toolRules | ForEach-Object { [string](Get-Prop -InputObject $_ -Name "resource") } |
        Where-Object { $_.StartsWith("shell:") } | ForEach-Object { $_.Substring(6) })
    $permissionShellDenies = @($permissions | Where-Object {
        (Get-Prop -InputObject $_ -Name "action") -eq "shell" -and
        (Get-Prop -InputObject $_ -Name "effect") -eq "deny"
    } | ForEach-Object { [string](Get-Prop -InputObject $_ -Name "resource") })
    $missingPermissionDenies = @($policyShellDenies | Where-Object { $permissionShellDenies -notcontains $_ })
    $missingPolicyDenies = @($permissionShellDenies | Where-Object { $policyShellDenies -notcontains $_ })
    if ($missingPermissionDenies.Count -eq 0 -and $missingPolicyDenies.Count -eq 0) {
        Add-Pass ("policy and permission shell hard denies match (" + $policyShellDenies.Count + " rules)")
    } else {
        if ($missingPermissionDenies.Count -gt 0) {
            Add-Fail ("shell deny rules missing from permissions: " + ($missingPermissionDenies -join ", "))
        }
        if ($missingPolicyDenies.Count -gt 0) {
            Add-Fail ("shell deny rules missing from policies: " + ($missingPolicyDenies -join ", "))
        }
    }

    Assert-Effect -Rules $permissions -Action "shell" -Resource "git status" -Expected "allow" -Label "permissions allow git status"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "git push origin main" -Expected "ask" -Label "permissions ask git push"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "git push --force origin main" -Expected "deny" -Label "permissions deny force push"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "git reset --hard HEAD" -Expected "deny" -Label "permissions deny git reset --hard"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "Remove-Item -Recurse -Force C:\tmp\victim" -Expected "deny" -Label "permissions deny recursive Remove-Item"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "& Remove-Item -Recurse -Force C:\tmp\victim" -Expected "deny" -Label "permissions deny call-operator Remove-Item"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "Remove-Item C:\tmp\file.txt" -Expected "ask" -Label "permissions ask non-recursive Remove-Item"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "cmd /k rd /s /q C:\tmp\victim" -Expected "deny" -Label "permissions deny cmd /k recursive delete"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "Format-Volume -DriveLetter D" -Expected "deny" -Label "permissions deny Format-Volume"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "& Stop-Computer -Force" -Expected "deny" -Label "permissions deny wrapped Stop-Computer"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "Start-Process pwsh -Verb RunAs" -Expected "deny" -Label "permissions deny elevation"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "Start-Process -FilePath pwsh -Verb `"RunAs`"" -Expected "deny" -Label "permissions deny quoted elevation"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "Start-Process notepad.exe" -Expected "ask" -Label "permissions ask Start-Process"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "Set-ExecutionPolicy RemoteSigned" -Expected "ask" -Label "permissions ask execution policy change"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "Invoke-WebRequest https://example.com" -Expected "ask" -Label "permissions ask web request"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "schtasks /create /tn evil /tr calc.exe" -Expected "deny" -Label "permissions deny schtasks create"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "schtasks /query" -Expected "ask" -Label "permissions ask schtasks query"
    Assert-Effect -Rules $permissions -Action "shell" -Resource "bcdedit /enum" -Expected "ask" -Label "permissions ask bcdedit enum"

    Assert-Effect -Rules $permissions -Action "read" -Resource "C:/project/.env" -Expected "ask" -Label "permissions ask reading .env"
    Assert-Effect -Rules $permissions -Action "edit" -Resource "C:/project/.env.local" -Expected "ask" -Label "permissions ask editing .env.local"
    Assert-Effect -Rules $permissions -Action "read" -Resource "C:/project/.env.example" -Expected "allow" -Label "permissions allow reading .env.example"
    Assert-Effect -Rules $permissions -Action "edit" -Resource "C:/project/.env.example" -Expected "allow" -Label "permissions allow editing .env.example"
    Assert-Effect -Rules $permissions -Action "external_directory" -Resource "C:/other-project/file.txt" -Expected "ask" -Label "permissions ask external_directory"

    $secretRuleResources = @(
        "~/.ssh/*",
        "~/.aws/*",
        "~/.azure/*",
        "~/.gnupg/*",
        "~/.config/gh/*",
        "~/.kube/config",
        "~/.docker/config.json",
        "~/AppData/Roaming/GitHub CLI/*",
        "~/AppData/Local/GitHub CLI/*",
        "~/.git-credentials",
        "~/.netrc",
        "~/.npmrc",
        "~/.pypirc",
        "*.pem",
        "*.key",
        "*.pfx",
        "*.p12",
        "*.ppk"
    )
    foreach ($resource in $secretRuleResources) {
        Assert-SecretDenyPair -Rules $permissions -Resource $resource
    }
}

$agentsResult = Invoke-OpenCode -Arguments @("debug", "agents", "--standalone")
$agents = @()
$agentsParsed = $false
if ($agentsResult.ExitCode -ne 0) {
    Add-Fail ("opencode debug agents --standalone failed with exit code " + $agentsResult.ExitCode)
} else {
    $parsedAgents = $null
    try {
        $parsedAgents = $agentsResult.Output | ConvertFrom-Json
        if ($null -ne $parsedAgents) { $agents = @($parsedAgents) }
        $agentsParsed = $true
        Add-Pass "opencode debug agents --standalone returned JSON"
    } catch {
        Add-Fail ("opencode debug agents --standalone returned invalid JSON: " + $_.Exception.Message)
    }
}

if ($agentsParsed) {
    $expectedAgentModels = @(
        [pscustomobject]@{ Id = "build"; Model = "deepseek-v4.1-flash-free"; Variant = "max" },
        [pscustomobject]@{ Id = "plan"; Model = "deepseek-v4.1-flash-free"; Variant = "max" },
        [pscustomobject]@{ Id = "explore"; Model = "deepseek-v4.1-flash-free"; Variant = "max" },
        [pscustomobject]@{ Id = "general"; Model = "deepseek-v4.1-flash-free"; Variant = "max" },
        [pscustomobject]@{ Id = "title"; Model = "deepseek-v4.1-flash-free"; Variant = "max" },
        [pscustomobject]@{ Id = "summary"; Model = "deepseek-v4.1-flash-free"; Variant = "max" },
        [pscustomobject]@{ Id = "compaction"; Model = "deepseek-v4.1-flash-free"; Variant = "max" },
        [pscustomobject]@{ Id = "orchestrator"; Model = "deepseek-v4.1-flash-free"; Variant = "max" },
        [pscustomobject]@{ Id = "architect"; Model = "subq-savant-1.4-free"; Variant = "high" },
        [pscustomobject]@{ Id = "implementer"; Model = "flint-v1.1-free"; Variant = $null },
        [pscustomobject]@{ Id = "tester"; Model = "nemotron-3.5-lightning-free"; Variant = $null },
        [pscustomobject]@{ Id = "reviewer"; Model = "big-pickle"; Variant = $null }
    )
    foreach ($expected in $expectedAgentModels) {
        $agent = Get-Agent -Agents $agents -Id $expected.Id
        if ($null -eq $agent) {
            Add-Fail ("agent missing from debug agents: " + $expected.Id)
            continue
        }
        $model = Get-Prop -InputObject $agent -Name "model"
        Assert-Equal (Get-Prop -InputObject $model -Name "providerID") "opencode" ("agent " + $expected.Id + " provider")
        Assert-Equal (Get-Prop -InputObject $model -Name "id") $expected.Model ("agent " + $expected.Id + " model")
        Assert-Equal (Get-Prop -InputObject $model -Name "variant") $expected.Variant ("agent " + $expected.Id + " variant")
    }

    $build = Get-Agent -Agents $agents -Id "build"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "git status" -Expected "allow" -Label "build: git status"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "git add file.txt" -Expected "allow" -Label "build: git add"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "git commit -m msg" -Expected "allow" -Label "build: git commit"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "git commit --amend -m msg" -Expected "ask" -Label "build: git commit --amend"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "git push origin main" -Expected "ask" -Label "build: git push"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "git push --force origin main" -Expected "deny" -Label "build: force push"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "mkdir tmp" -Expected "allow" -Label "build: mkdir"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "dotnet build MyApp.csproj" -Expected "allow" -Label "build: dotnet build"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "Remove-Item -Recurse -Force C:\tmp\victim" -Expected "deny" -Label "build: recursive Remove-Item"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "Remove-Item C:\tmp\file.txt" -Expected "ask" -Label "build: non-recursive Remove-Item"
    Assert-CommandEffect -Agent $build -Action "shell" -Resource "Get-ChildItem ." -Expected "ask" -Label "build: unknown shell command"

    $homeDir = $script:HomeDir
    $sshKey = Join-Path (Join-Path $homeDir ".ssh") "id_rsa"
    $awsCredentials = Join-Path (Join-Path $homeDir ".aws") "credentials"
    $githubHosts = Join-Path (Join-Path (Join-Path (Join-Path $homeDir "AppData") "Roaming") "GitHub CLI") "hosts.yml"
    $npmrc = Join-Path $homeDir ".npmrc"
    $gitCredentials = Join-Path $homeDir ".git-credentials"
    $planFile = Join-Path (Join-Path (Join-Path $homeDir ".opencode") "plan") "notes.md"

    Assert-CommandEffect -Agent $build -Action "read" -Resource $sshKey -Expected "deny" -Label "build: read SSH key"
    Assert-CommandEffect -Agent $build -Action "edit" -Resource $sshKey -Expected "deny" -Label "build: edit SSH key"
    Assert-CommandEffect -Agent $build -Action "read" -Resource $awsCredentials -Expected "deny" -Label "build: read AWS credentials"
    Assert-CommandEffect -Agent $build -Action "external_directory" -Resource $sshKey -Expected "deny" -Label "build: external SSH key"
    Assert-CommandEffect -Agent $build -Action "read" -Resource $githubHosts -Expected "deny" -Label "build: read GitHub CLI hosts"
    Assert-CommandEffect -Agent $build -Action "external_directory" -Resource $githubHosts -Expected "deny" -Label "build: external GitHub CLI hosts"
    Assert-CommandEffect -Agent $build -Action "read" -Resource $npmrc -Expected "deny" -Label "build: read .npmrc"
    Assert-CommandEffect -Agent $build -Action "read" -Resource $gitCredentials -Expected "deny" -Label "build: read .git-credentials"
    Assert-CommandEffect -Agent $build -Action "read" -Resource "C:/project/cert.pem" -Expected "deny" -Label "build: read .pem"
    Assert-CommandEffect -Agent $build -Action "read" -Resource "C:/project/cert.pfx" -Expected "deny" -Label "build: read .pfx"
    Assert-CommandEffect -Agent $build -Action "read" -Resource "C:/project/.env" -Expected "ask" -Label "build: read .env"
    Assert-CommandEffect -Agent $build -Action "edit" -Resource "C:/project/.env.local" -Expected "ask" -Label "build: edit .env.local"
    Assert-CommandEffect -Agent $build -Action "read" -Resource "C:/project/.env.example" -Expected "allow" -Label "build: read .env.example"
    Assert-CommandEffect -Agent $build -Action "read" -Resource "C:/project/src/main.go" -Expected "allow" -Label "build: ordinary file read allowed"

    $plan = Get-Agent -Agents $agents -Id "plan"
    Assert-CommandEffect -Agent $plan -Action "shell" -Resource "git status" -Expected "allow" -Label "plan: git status"
    Assert-CommandEffect -Agent $plan -Action "shell" -Resource "Get-ChildItem ." -Expected "deny" -Label "plan: non-readonly shell denied"
    Assert-CommandEffect -Agent $plan -Action "shell" -Resource "Remove-Item -Recurse -Force C:\tmp\x" -Expected "deny" -Label "plan: recursive delete denied"
    Assert-CommandEffect -Agent $plan -Action "edit" -Resource "C:/project/src/main.go" -Expected "deny" -Label "plan: edit denied"
    Assert-CommandEffect -Agent $plan -Action "edit" -Resource $planFile -Expected "allow" -Label "plan: plan file edit allowed"
    Assert-CommandEffect -Agent $plan -Action "external_directory" -Resource $planFile -Expected "allow" -Label "plan: external plan directory allowed"
    Assert-CommandEffect -Agent $plan -Action "subagent" -Resource "explore" -Expected "deny" -Label "plan: subagent denied"

    $explore = Get-Agent -Agents $agents -Id "explore"
    Assert-CommandEffect -Agent $explore -Action "shell" -Resource "git status" -Expected "deny" -Label "explore: shell denied"
    Assert-CommandEffect -Agent $explore -Action "edit" -Resource "C:/project/src/main.go" -Expected "deny" -Label "explore: edit denied"
    Assert-CommandEffect -Agent $explore -Action "subagent" -Resource "explore" -Expected "deny" -Label "explore: subagent denied"

    $architect = Get-Agent -Agents $agents -Id "architect"
    Assert-CommandEffect -Agent $architect -Action "shell" -Resource "git status" -Expected "allow" -Label "architect: readonly git allowed"
    Assert-CommandEffect -Agent $architect -Action "shell" -Resource "Get-ChildItem ." -Expected "deny" -Label "architect: other shell denied"
    Assert-CommandEffect -Agent $architect -Action "edit" -Resource "C:/project/src/main.go" -Expected "deny" -Label "architect: edit denied"
    Assert-CommandEffect -Agent $architect -Action "subagent" -Resource "explore" -Expected "deny" -Label "architect: subagent denied"

    $reviewer = Get-Agent -Agents $agents -Id "reviewer"
    Assert-CommandEffect -Agent $reviewer -Action "shell" -Resource "git diff" -Expected "allow" -Label "reviewer: readonly git allowed"
    Assert-CommandEffect -Agent $reviewer -Action "shell" -Resource "Get-ChildItem ." -Expected "deny" -Label "reviewer: other shell denied"
    Assert-CommandEffect -Agent $reviewer -Action "edit" -Resource "C:/project/src/main.go" -Expected "deny" -Label "reviewer: edit denied"
    Assert-CommandEffect -Agent $reviewer -Action "subagent" -Resource "explore" -Expected "deny" -Label "reviewer: subagent denied"

    $implementer = Get-Agent -Agents $agents -Id "implementer"
    Assert-CommandEffect -Agent $implementer -Action "shell" -Resource "git commit -m msg" -Expected "allow" -Label "implementer: git commit"
    Assert-CommandEffect -Agent $implementer -Action "shell" -Resource "git commit --amend -m msg" -Expected "ask" -Label "implementer: git commit --amend"
    Assert-CommandEffect -Agent $implementer -Action "shell" -Resource "git push origin main" -Expected "ask" -Label "implementer: git push"
    Assert-CommandEffect -Agent $implementer -Action "shell" -Resource "Remove-Item -Recurse -Force C:\tmp\x" -Expected "deny" -Label "implementer: recursive delete denied"
    Assert-CommandEffect -Agent $implementer -Action "subagent" -Resource "explore" -Expected "deny" -Label "implementer: subagent denied"

    $tester = Get-Agent -Agents $agents -Id "tester"
    Assert-CommandEffect -Agent $tester -Action "edit" -Resource "C:/project/tests/foo_test.go" -Expected "allow" -Label "tester: edit test file allowed"
    Assert-CommandEffect -Agent $tester -Action "edit" -Resource "C:/project/src/main.go" -Expected "deny" -Label "tester: edit production file denied"
    Assert-CommandEffect -Agent $tester -Action "shell" -Resource "git status" -Expected "allow" -Label "tester: git status allowed"
    Assert-CommandEffect -Agent $tester -Action "subagent" -Resource "explore" -Expected "deny" -Label "tester: subagent denied"

    $orchestrator = Get-Agent -Agents $agents -Id "orchestrator"
    Assert-CommandEffect -Agent $orchestrator -Action "subagent" -Resource "architect" -Expected "allow" -Label "orchestrator: architect subagent allowed"
    Assert-CommandEffect -Agent $orchestrator -Action "subagent" -Resource "implementer" -Expected "allow" -Label "orchestrator: implementer subagent allowed"
    Assert-CommandEffect -Agent $orchestrator -Action "subagent" -Resource "tester" -Expected "allow" -Label "orchestrator: tester subagent allowed"
    Assert-CommandEffect -Agent $orchestrator -Action "subagent" -Resource "reviewer" -Expected "allow" -Label "orchestrator: reviewer subagent allowed"
    Assert-CommandEffect -Agent $orchestrator -Action "subagent" -Resource "explore" -Expected "allow" -Label "orchestrator: explore subagent allowed"
    Assert-CommandEffect -Agent $orchestrator -Action "subagent" -Resource "general" -Expected "allow" -Label "orchestrator: general subagent allowed"
    Assert-CommandEffect -Agent $orchestrator -Action "subagent" -Resource "unknown" -Expected "deny" -Label "orchestrator: unknown subagent denied"
    Assert-CommandEffect -Agent $orchestrator -Action "shell" -Resource "git commit -m msg" -Expected "allow" -Label "orchestrator: git commit"
    Assert-CommandEffect -Agent $orchestrator -Action "shell" -Resource "git push origin main" -Expected "ask" -Label "orchestrator: git push"

    $general = Get-Agent -Agents $agents -Id "general"
    Assert-CommandEffect -Agent $general -Action "subagent" -Resource "explore" -Expected "deny" -Label "general: subagent denied"

    $title = Get-Agent -Agents $agents -Id "title"
    Assert-CommandEffect -Agent $title -Action "shell" -Resource "git status" -Expected "deny" -Label "title: shell denied"
    Assert-CommandEffect -Agent $title -Action "read" -Resource "C:/project/README.md" -Expected "deny" -Label "title: read denied"
    Assert-CommandEffect -Agent $title -Action "edit" -Resource "C:/project/README.md" -Expected "deny" -Label "title: edit denied"

    $summary = Get-Agent -Agents $agents -Id "summary"
    Assert-CommandEffect -Agent $summary -Action "shell" -Resource "git status" -Expected "deny" -Label "summary: shell denied"
    Assert-CommandEffect -Agent $summary -Action "edit" -Resource "C:/project/README.md" -Expected "deny" -Label "summary: edit denied"
}

$modelsResult = Invoke-OpenCode -Arguments @("models", "--standalone")
if ($modelsResult.ExitCode -ne 0) {
    Add-Fail ("opencode models --standalone failed with exit code " + $modelsResult.ExitCode)
} else {
    $modelsText = Remove-Ansi -Text $modelsResult.Output
    $availableModels = @($modelsText -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" })
    $requiredModels = @(
        "opencode/deepseek-v4.1-flash-free",
        "opencode/subq-savant-1.4-free",
        "opencode/flint-v1.1-free",
        "opencode/nemotron-3.5-lightning-free",
        "opencode/big-pickle"
    )
    foreach ($modelId in $requiredModels) {
        Assert-True ($availableModels -contains $modelId) ("catalog has model " + $modelId)
    }
}

if ($SkipMcp) {
    Add-Warn "skipped live MCP check (-SkipMcp)"
} else {
    $mcpResult = Invoke-OpenCode -Arguments @("mcp", "list") -MergeStderr
    $mcpText = Remove-Ansi -Text $mcpResult.Output
    if ($mcpResult.ExitCode -ne 0) {
        Add-Fail ("opencode mcp list failed with exit code " + $mcpResult.ExitCode + ": " + $mcpText)
    } elseif ($mcpText -notmatch '(?im)\bcontext7\b') {
        Add-Fail ("opencode mcp list did not list context7: " + $mcpText)
    } else {
        Add-Pass "opencode mcp list reports context7"
        if ($mcpText -match '(?im)\bcontext7\b[^\r\n]*\bconnected\b') {
            Add-Pass "context7 is connected"
        } else {
            Add-Warn "context7 is not connected; authenticate with 'opencode mcp auth context7' if prompted"
        }
    }
}

Complete-Verification
