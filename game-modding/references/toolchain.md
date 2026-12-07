# Verified Modding Toolchain & Sourcing Policy

> **Security Rule:** Download every tool **strictly from its official GitHub Releases page** (or official NuGet/Microsoft feed). Treat all community reverse-engineering binaries as untrusted third-party executables—verify hashes/publishers and never download re-uploaded packs from random sites.

---

## 1. Unity (Mono)
* **Mod Loader:** `BepInEx 5` (`BepInEx/BepInEx` GitHub Releases)
* **Decompilers / Inspection:** `dnSpyEx` (`dnSpyEx/dnSpy`) or `ILSpy` (`icsharpcode/ILSpy`)
* **Build Packages (NuGet):** `BepInEx.Templates`, `BepInEx.AssemblyPublicizer.MSBuild`, `UnityEngine.Modules` (pin to exact game Unity version)
* **Assets:** `AssetStudio` (inspection), `UABEA` (`nesrak1/UABEA`)

## 2. Unity (IL2CPP)
* **Mod Loader:** `BepInEx 6 (Bleeding Edge)` (`builds.bepinex.dev` — **pin exact BE build number** in `.csproj`) or `MelonLoader` (never install both simultaneously)
* **Metadata & Dummy DLL Inspection:** `Cpp2IL` (`SamboyCoding/Cpp2IL`) or `Il2CppDumper` (`Perfare/Il2CppDumper`)
* **Assets / Addressables:** `UABEA`, Unity Editor matching exact `UnityPlayer.dll` `ProductVersion` for building additive Addressables catalogs

## 3. Unreal Engine (UE4 & UE5)
* **Runtime Scripting / Inspection:** `UE4SS` (`UE4SS-RE/RE-UE4SS` GitHub Releases)
* **Asset Inspection:** `FModel` (`4sval/FModel`)
* **Asset Editing:** `UAssetGUI` (`atenfyr/UAssetGUI`)
* **UE5 IoStore Packaging (`.pak` + `.utoc` + `.ucas`):** `retoc` (`trumank/retoc`) or official Unreal Mod Kit / `UnrealPak`

## 4. Godot
* **Inspection / Extraction:** `GDRE Tools` (`GDRETools/gdsdecomp`)
* **Packaging:** Official Godot Editor (matching engine major.minor version) exporting `.pck` mod packs

## 5. GameMaker & Binary Patching
* **GameMaker (VM `data.win`):** `UndertaleModTool` (`UnderminersTeam/UndertaleModTool`)
* **Legal Diff Distribution:** `xdelta3` (`jmacd/xdelta`) — distribute binary diffs only, never original game archives
