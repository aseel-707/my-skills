<#
.SYNOPSIS
    Policy-enforced mod project scaffolder (Unity BepInEx Mono/IL2CPP & Unreal UE4SS Lua).
.DESCRIPTION
    Consumes Inspect-Game.ps1 JSON, validates ModName/Author strictly, enforces Phase 0
    anti-cheat & engine-match policy (refuses Mono on IL2CPP and empty BepInEx\interop),
    generates a clean BepInEx project (.csproj + .csproj.user with local GameDir + .gitignore
    + Plugin.cs with ConfigEntry<bool> Soft-Remove toggles + ledger-aware post-build copy)
    or a UE4SS Lua mod (Scripts/main.lua + enabled.txt).
    Exit codes: 0=OK, 1=Error, 2=Policy Blocked.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$InspectJson,

    [Parameter(Mandatory = $true)]
    [string]$ModName,

    [Parameter(Mandatory = $true)]
    [string]$Author,

    [Parameter(Mandatory = $true)]
    [string]$OutDir,

    [string]$BackupDir,

    [ValidateSet("Auto", "BepInEx", "UE4SS")]
    [string]$Target = "Auto",

    [switch]$OfficialOfflineModeConfirmed
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-JsonOut {
    param([object]$Obj, [int]$Code)
    Write-Output ($Obj | ConvertTo-Json -Depth 10)
    exit $Code
}

function Write-Utf8NoBom {
    param([string]$Path, [string]$Text)
    $parent = Split-Path -Path $Path -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($false))
}

try {
    if ($ModName -notmatch '^[A-Za-z][A-Za-z0-9_]{1,63}$') {
        Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "Invalid -ModName '$ModName'. Must match ^[A-Za-z][A-Za-z0-9_]{1,63}$." }) 1
    }
    if ($Author -notmatch '^[A-Za-z][A-Za-z0-9_.-]{1,63}$') {
        Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "Invalid -Author '$Author'. Must match ^[A-Za-z][A-Za-z0-9_.-]{1,63}$." }) 1
    }
    if (-not (Test-Path -LiteralPath $InspectJson)) {
        Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "InspectJson not found: $InspectJson" }) 1
    }

    $info = Get-Content -LiteralPath $InspectJson -Raw -Encoding UTF8 | ConvertFrom-Json

    # Phase 0 Policy Gate
    if (@($info.antiCheatDetected).Count -gt 0 -and -not $OfficialOfflineModeConfirmed) {
        Write-JsonOut ([PSCustomObject]@{
            schemaVersion = 1
            ok            = $false
            error         = "Policy block: Anti-Cheat detected ($($info.antiCheatDetected -join ', ')). Pass -OfficialOfflineModeConfirmed only if the game has a developer-supported offline mode."
        }) 2
    }

    if ($Target -eq "Auto") {
        if ($info.engine -eq "Unity") { $Target = "BepInEx" }
        elseif ($info.engine -eq "Unreal") { $Target = "UE4SS" }
        else {
            Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "No built-in scaffold for engine '$($info.engine)'. Use manual recipe from engine-modding-matrix.md." }) 2
        }
    }

    $guid = "com.$($Author.ToLowerInvariant()).$($ModName.ToLowerInvariant())"
    $createdFiles = [System.Collections.Generic.List[string]]::new()

    if ($Target -eq "BepInEx") {
        if ($info.engine -ne "Unity") {
            Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "Policy block: BepInEx scaffold requires a Unity game (detected '$($info.engine)')." }) 2
        }

        $isIl2Cpp = ($info.subEngine -eq "IL2CPP")
        if ($isIl2Cpp -and -not $info.il2cppInteropReady) {
            Write-JsonOut ([PSCustomObject]@{
                schemaVersion = 1
                ok            = $false
                error         = "Policy block: Unity IL2CPP detected, but BepInEx\interop is missing or empty. Launch the game ONCE with BepInEx 6 installed to generate interop assemblies first."
            }) 2
        }

        $tfm = if ($info.targetFramework) { $info.targetFramework } elseif ($isIl2Cpp) { "net6.0" } else { "netstandard2.0" }
        $unityVer = if ($info.engineVersion) { $info.engineVersion } else { "2022.3.0" }
        $backupScriptPath = Join-Path $PSScriptRoot "Backup-GameFiles.ps1"

        $postBuildRegister = ""
        if ($BackupDir) {
            $postBuildRegister = "    <Exec Command=`"powershell -ExecutionPolicy Bypass -File &quot;$backupScriptPath&quot; -Register -BackupDir &quot;$BackupDir&quot; -Paths &quot;BepInEx\plugins\$guid\`$(TargetFileName)&quot;`" />"
        }

        if (-not $isIl2Cpp) {
            $csproj = @"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>$tfm</TargetFramework>
    <AssemblyName>$ModName</AssemblyName>
    <Version>1.0.0</Version>
    <AllowUnsafeBlocks>true</AllowUnsafeBlocks>
    <LangVersion>latest</LangVersion>
    <RestoreAdditionalProjectSources>https://nuget.bepinex.dev/v3/index.json</RestoreAdditionalProjectSources>
  </PropertyGroup>

  <ItemGroup>
    <PackageReference Include="BepInEx.Analyzers" Version="1.*" PrivateAssets="all" />
    <PackageReference Include="BepInEx.Core" Version="5.*" />
    <PackageReference Include="BepInEx.AssemblyPublicizer.MSBuild" Version="0.4.2" PrivateAssets="all" />
    <PackageReference Include="UnityEngine.Modules" Version="$unityVer" IncludeAssets="compile" />
  </ItemGroup>

  <ItemGroup Condition="Exists('`$(GameDir)')">
    <Reference Include="`$(GameDir)\*_Data\Managed\Assembly-CSharp.dll" Publicize="true" Private="false" />
  </ItemGroup>

  <Target Name="CopyToBepInEx" AfterTargets="Build" Condition="Exists('`$(GameDir)\BepInEx\plugins')">
    <MakeDir Directories="`$(GameDir)\BepInEx\plugins\$guid" />
    <Copy SourceFiles="`$(TargetPath)" DestinationFolder="`$(GameDir)\BepInEx\plugins\$guid" />
$postBuildRegister
  </Target>
</Project>
"@
            $pluginCs = @"
using BepInEx;
using BepInEx.Configuration;
using HarmonyLib;

namespace $ModName
{
    [BepInPlugin(PluginGuid, PluginName, PluginVersion)]
    public class Plugin : BaseUnityPlugin
    {
        public const string PluginGuid = "$guid";
        public const string PluginName = "$ModName";
        public const string PluginVersion = "1.0.0";

        internal static ConfigEntry<bool> EnableMod;
        internal static ConfigEntry<bool> EnableSoftRemoveFeature;
        private Harmony _harmony;

        private void Awake()
        {
            EnableMod = Config.Bind("General", "EnableMod", true, "Master toggle for $ModName.");
            EnableSoftRemoveFeature = Config.Bind("Features", "EnableSoftRemove", false, "Toggle soft-remove filter without rebuilding.");

            if (!EnableMod.Value)
            {
                Logger.LogInfo($"[{PluginName}] Disabled via config.");
                return;
            }

            _harmony = new Harmony(PluginGuid);
            _harmony.PatchAll();
            Logger.LogInfo($"[{PluginName}] Loaded (GUID: {PluginGuid}).");
        }

        private void OnDestroy()
        {
            _harmony?.UnpatchSelf();
        }
    }
}
"@
        } else {
            # IL2CPP: BepInEx 6 pinned BE version, net6.0, references BepInEx\interop, no Publicizer needed
            $csproj = @"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net6.0</TargetFramework>
    <AssemblyName>$ModName</AssemblyName>
    <Version>1.0.0</Version>
    <AllowUnsafeBlocks>true</AllowUnsafeBlocks>
    <LangVersion>latest</LangVersion>
    <RestoreAdditionalProjectSources>https://nuget.bepinex.dev/v3/index.json</RestoreAdditionalProjectSources>
  </PropertyGroup>

  <ItemGroup>
    <PackageReference Include="BepInEx.Unity.IL2CPP" Version="6.0.0-be.725" IncludeAssets="compile" />
    <PackageReference Include="BepInEx.PluginInfoProps" Version="2.*" />
  </ItemGroup>

  <ItemGroup Condition="Exists('`$(GameDir)\BepInEx\interop')">
    <Reference Include="`$(GameDir)\BepInEx\interop\Assembly-CSharp.dll" Private="false" />
    <Reference Include="`$(GameDir)\BepInEx\interop\Il2Cppmscorlib.dll" Private="false" />
    <Reference Include="`$(GameDir)\BepInEx\interop\UnityEngine.CoreModule.dll" Private="false" />
  </ItemGroup>

  <Target Name="CopyToBepInEx" AfterTargets="Build" Condition="Exists('`$(GameDir)\BepInEx\plugins')">
    <MakeDir Directories="`$(GameDir)\BepInEx\plugins\$guid" />
    <Copy SourceFiles="`$(TargetPath)" DestinationFolder="`$(GameDir)\BepInEx\plugins\$guid" />
$postBuildRegister
  </Target>
</Project>
"@
            $pluginCs = @"
using BepInEx;
using BepInEx.Configuration;
using BepInEx.Unity.IL2CPP;
using HarmonyLib;

namespace $ModName
{
    [BepInPlugin(PluginGuid, PluginName, PluginVersion)]
    public class Plugin : BasePlugin
    {
        public const string PluginGuid = "$guid";
        public const string PluginName = "$ModName";
        public const string PluginVersion = "1.0.0";

        internal static ConfigEntry<bool> EnableMod;
        internal static ConfigEntry<bool> EnableSoftRemoveFeature;
        private Harmony _harmony;

        public override void Load()
        {
            EnableMod = Config.Bind("General", "EnableMod", true, "Master toggle for $ModName.");
            EnableSoftRemoveFeature = Config.Bind("Features", "EnableSoftRemove", false, "Toggle soft-remove filter without rebuilding.");

            if (!EnableMod.Value)
            {
                Log.LogInfo($"[{PluginName}] Disabled via config.");
                return;
            }

            // NOTE: Register custom MonoBehaviours with ClassInjector.RegisterTypeInIl2Cpp<T>() before AddComponent.
            _harmony = new Harmony(PluginGuid);
            _harmony.PatchAll();
            Log.LogInfo($"[{PluginName}] Loaded IL2CPP plugin (GUID: {PluginGuid}). Verify Vertical Slice hook logs to confirm no method inlining.");
        }

        public override bool Unload()
        {
            _harmony?.UnpatchSelf();
            return base.Unload();
        }
    }
}
"@
        }

        $csprojUser = @"
<Project>
  <PropertyGroup>
    <GameDir>$($info.gameDir)</GameDir>
  </PropertyGroup>
</Project>
"@
        $gitignore = @"
bin/
obj/
*.csproj.user
.vs/
"@

        $p1 = Join-Path $OutDir "$ModName.csproj"
        $p2 = Join-Path $OutDir "$ModName.csproj.user"
        $p3 = Join-Path $OutDir "Plugin.cs"
        $p4 = Join-Path $OutDir ".gitignore"
        Write-Utf8NoBom -Path $p1 -Text $csproj
        Write-Utf8NoBom -Path $p2 -Text $csprojUser
        Write-Utf8NoBom -Path $p3 -Text $pluginCs
        Write-Utf8NoBom -Path $p4 -Text $gitignore
        $createdFiles.AddRange([string[]]@($p1, $p2, $p3, $p4))

        Write-JsonOut ([PSCustomObject]@{
            schemaVersion   = 1
            ok              = $true
            target          = "BepInEx"
            subEngine       = $info.subEngine
            targetFramework = $tfm
            guid            = $guid
            createdFiles    = @($createdFiles)
        }) 0
    }

    if ($Target -eq "UE4SS") {
        if ($info.engine -ne "Unreal") {
            Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "Policy block: UE4SS scaffold requires an Unreal game (detected '$($info.engine)')." }) 2
        }
        $mainLua = @"
-- $ModName ($guid) - UE4SS Lua Mod
-- Note: RegisterHook works ONLY on UFunction methods. Always nil-check objects.

local ENABLE_MOD = true

if not ENABLE_MOD then
    print("[$ModName] Disabled.\n")
    return
end

print("[$ModName] Loaded successfully.\n")

-- Example Vertical Slice UFunction hook:
-- RegisterHook("/Script/Engine.PlayerController:ClientRestart", function(Context, NewPawn)
--     local pc = Context:get()
--     if pc == nil or not pc:IsValid() then return end
--     print("[$ModName] Vertical slice hook fired!\n")
-- end)
"@
        $p1 = Join-Path $OutDir "Scripts\main.lua"
        $p2 = Join-Path $OutDir "enabled.txt"
        Write-Utf8NoBom -Path $p1 -Text $mainLua
        Write-Utf8NoBom -Path $p2 -Text ""
        $createdFiles.AddRange([string[]]@($p1, $p2))

        Write-JsonOut ([PSCustomObject]@{
            schemaVersion     = 1
            ok                = $true
            target            = "UE4SS"
            guid              = $guid
            detectedUe4ssMods = $info.ue4ssModsPath
            createdFiles      = @($createdFiles)
        }) 0
    }
} catch {
    Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = $_.Exception.Message }) 1
}
