[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ProjectFile,
    [Parameter(Mandatory=$true)][string]$EngineRoot,
    [switch]$Build
)
$ErrorActionPreference = "Stop"
$projectPath = (Resolve-Path $ProjectFile).Path
$enginePath = (Resolve-Path $EngineRoot).Path
$projectDir = Split-Path -Parent $projectPath
$projectName = [IO.Path]::GetFileNameWithoutExtension($projectPath)
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$sourcePlugin = Join-Path $repoRoot "Plugins\MMDGMorphRuntime"
$targetPlugin = Join-Path $projectDir "Plugins\MMDGMorphRuntime"
$buildBat = Join-Path $enginePath "Engine\Build\BatchFiles\Build.bat"
if (!(Test-Path $sourcePlugin)) { throw "Plugin source folder not found: $sourcePlugin" }
if (!(Test-Path $buildBat)) { throw "Unreal Build.bat not found: $buildBat" }
$backup = "$projectPath.mmdg-backup"
Copy-Item -LiteralPath $projectPath -Destination $backup -Force
$uproject = Get-Content -LiteralPath $projectPath -Raw | ConvertFrom-Json
if ($null -eq $uproject.Plugins) { $uproject | Add-Member -MemberType NoteProperty -Name Plugins -Value @() }
$pluginEntry = @($uproject.Plugins | Where-Object { $_.Name -eq "MMDGMorphRuntime" }) | Select-Object -First 1
if ($null -eq $pluginEntry) {
    $uproject.Plugins = @($uproject.Plugins) + @([pscustomobject]@{ Name="MMDGMorphRuntime"; Enabled=$true })
} else { $pluginEntry.Enabled = $true }
$sourceDir = Join-Path $projectDir "Source"
$moduleDir = Join-Path $sourceDir $projectName
if (!(Test-Path $moduleDir)) {
    New-Item -ItemType Directory -Path (Join-Path $moduleDir "Private") -Force | Out-Null
    @"
using UnrealBuildTool;
public class $projectName : ModuleRules
{
    public $projectName(ReadOnlyTargetRules Target) : base(Target)
    {
        PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
        PublicDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine", "InputCore" });
    }
}
"@ | Set-Content -LiteralPath (Join-Path $moduleDir "$projectName.Build.cs") -Encoding utf8
    @"
#include "Modules/ModuleManager.h"
IMPLEMENT_PRIMARY_GAME_MODULE(FDefaultGameModuleImpl, $projectName, "$projectName");
"@ | Set-Content -LiteralPath (Join-Path $moduleDir "Private\$projectName.cpp") -Encoding utf8
}
$gameTarget = Join-Path $sourceDir ($projectName + ".Target.cs")
if (!(Test-Path $gameTarget)) {
    @"
using UnrealBuildTool;
public class $($projectName)Target : TargetRules
{
    public $($projectName)Target(TargetInfo Target) : base(Target)
    {
        Type = TargetType.Game;
        ExtraModuleNames.Add("$projectName");
    }
}
"@ | Set-Content -LiteralPath $gameTarget -Encoding utf8
}
$editorTarget = Join-Path $sourceDir ($projectName + "Editor.Target.cs")
if (!(Test-Path $editorTarget)) {
    @"
using UnrealBuildTool;
public class $($projectName)EditorTarget : TargetRules
{
    public $($projectName)EditorTarget(TargetInfo Target) : base(Target)
    {
        Type = TargetType.Editor;
        ExtraModuleNames.Add("$projectName");
    }
}
"@ | Set-Content -LiteralPath $editorTarget -Encoding utf8
}
if ($null -eq $uproject.Modules) { $uproject | Add-Member -MemberType NoteProperty -Name Modules -Value @() }
if (@($uproject.Modules | Where-Object { $_.Name -eq $projectName }).Count -eq 0) {
    $uproject.Modules = @($uproject.Modules) + @([pscustomobject]@{ Name=$projectName; Type="Runtime"; LoadingPhase="Default" })
}
$uproject | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $projectPath -Encoding utf8
if (Test-Path $targetPlugin) { Remove-Item -LiteralPath $targetPlugin -Recurse -Force }
New-Item -ItemType Directory -Path (Split-Path -Parent $targetPlugin) -Force | Out-Null
Copy-Item -LiteralPath $sourcePlugin -Destination $targetPlugin -Recurse
Write-Host "MMDG plugin installed and enabled."
Write-Host "Project: $projectPath"
Write-Host "Backup: $backup"
if ($Build) {
    $editorTargetName = $projectName + "Editor"
    $arguments = @($editorTargetName, "Win64", "Development", "-Project=$projectPath", "-WaitMutex")
    & $buildBat @arguments
    if ($LASTEXITCODE -ne 0) { throw "Unreal Editor target build failed: exit code $LASTEXITCODE" }
    Write-Host "Unreal Editor target build completed."
} else {
    Write-Host "Open the .uproject in Unreal Editor to generate IDE files, or rerun with -Build."
}
