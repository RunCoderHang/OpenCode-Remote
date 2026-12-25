#!/usr/bin/env python3
"""
Deterministic generator for apps/OpenCodeRemote/OpenCodeRemote.xcodeproj
Creates a dual-target (macOS + iOS) Xcode 14+ project sharing Sources/OpenCodeRemoteCore,
Sources/OpenCodeRemoteUI, Sources/OpenCodeRemoteApp, and AppResources/Assets.xcassets.
"""
import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
XCODEPROJ = ROOT / "OpenCodeRemote.xcodeproj"
SCHEMES_DIR = XCODEPROJ / "xcshareddata" / "xcschemes"


def oid(seed: str) -> str:
    return hashlib.sha1(f"OpenCodeRemote::{seed}".encode("utf-8")).hexdigest()[:24].upper()


def q(val: str) -> str:
    if val and all(c.isalnum() or c in "._/$" for c in val):
        return val
    escaped = val.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def collect_swift_files(rel_dir: str):
    base = ROOT / rel_dir
    files = sorted(p.relative_to(ROOT).as_posix() for p in base.rglob("*.swift"))
    return files


def build_group_tree(file_paths, file_ref_ids):
    """Builds nested PBXGroup objects mirroring directory hierarchy."""
    groups = {}  # dir_rel_path -> {"id": ..., "name": ..., "subdirs": set(), "files": []}

    def ensure_group(dir_path: str):
        if dir_path in groups:
            return
        parent = os.path.dirname(dir_path)
        if parent and parent != dir_path:
            ensure_group(parent)
            groups[parent]["subdirs"].add(dir_path)
        groups[dir_path] = {
            "id": oid(f"group::{dir_path}"),
            "name": os.path.basename(dir_path),
            "path": dir_path,
            "subdirs": set(),
            "files": [],
        }

    for fp in file_paths:
        d = os.path.dirname(fp)
        ensure_group(d)
        groups[d]["files"].append(fp)

    return groups


def main():
    core_files = collect_swift_files("Sources/OpenCodeRemoteCore")
    ui_files = collect_swift_files("Sources/OpenCodeRemoteUI")
    app_files = collect_swift_files("Sources/OpenCodeRemoteApp")
    test_files = collect_swift_files("Tests/OpenCodeRemoteCoreTests")

    all_swift = core_files + ui_files + app_files + test_files
    extra_files = [
        ("AppResources/Assets.xcassets", "folder.assetcatalog"),
        ("AppResources/macOS-Info.plist", "text.plist.xml"),
        ("AppResources/iOS-Info.plist", "text.plist.xml"),
        ("AppResources/OpenCodeRemote-macOS.entitlements", "text.plist.entitlements"),
    ]

    file_ref_ids = {}
    file_refs_section = []

    for fp in all_swift:
        fid = oid(f"fileref::{fp}")
        file_ref_ids[fp] = fid
        name = os.path.basename(fp)
        file_refs_section.append(
            f"\t\t{fid} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = {q(name)}; path = {q(fp)}; sourceTree = SOURCE_ROOT; }};"
        )

    for fp, ftype in extra_files:
        fid = oid(f"fileref::{fp}")
        file_ref_ids[fp] = fid
        name = os.path.basename(fp)
        file_refs_section.append(
            f"\t\t{fid} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = {q(name)}; path = {q(fp)}; sourceTree = SOURCE_ROOT; }};"
        )

    # Product references
    prod_core_macos = oid("prod::libCore-macOS")
    prod_ui_macos = oid("prod::libUI-macOS")
    prod_app_macos = oid("prod::app-macOS")
    prod_core_ios = oid("prod::libCore-iOS")
    prod_ui_ios = oid("prod::libUI-iOS")
    prod_app_ios = oid("prod::app-iOS")

    products = [
        (prod_core_macos, "libOpenCodeRemoteCore_macOS.a", "archive.ar"),
        (prod_ui_macos, "libOpenCodeRemoteUI_macOS.a", "archive.ar"),
        (prod_app_macos, "OpenCode Remote.app", "wrapper.application"),
        (prod_core_ios, "libOpenCodeRemoteCore_iOS.a", "archive.ar"),
        (prod_ui_ios, "libOpenCodeRemoteUI_iOS.a", "archive.ar"),
        (prod_app_ios, "OpenCode Remote.app", "wrapper.application"),
    ]
    for pid, pname, ptype in products:
        file_refs_section.append(
            f"\t\t{pid} /* {pname} */ = {{isa = PBXFileReference; explicitFileType = {ptype}; includeInIndex = 0; path = {q(pname)}; sourceTree = BUILT_PRODUCTS_DIR; }};"
        )

    # Build files (separate per target so Xcode never shares build-file UUIDs across targets)
    build_files_section = []

    def make_build_files(target_tag: str, paths):
        ids = []
        for fp in paths:
            bf_id = oid(f"buildfile::{target_tag}::{fp}")
            ref_id = file_ref_ids[fp]
            name = os.path.basename(fp)
            build_files_section.append(
                f"\t\t{bf_id} /* {name} in {target_tag} */ = {{isa = PBXBuildFile; fileRef = {ref_id} /* {name} */; }};"
            )
            ids.append((bf_id, name))
        return ids

    bf_core_macos = make_build_files("Core-macOS", core_files)
    bf_core_ios = make_build_files("Core-iOS", core_files)
    bf_ui_macos = make_build_files("UI-macOS", ui_files)
    bf_ui_ios = make_build_files("UI-iOS", ui_files)
    bf_app_macos_src = make_build_files("App-macOS-Src", app_files)
    bf_app_ios_src = make_build_files("App-iOS-Src", app_files)
    bf_app_macos_res = make_build_files("App-macOS-Res", ["AppResources/Assets.xcassets"])
    bf_app_ios_res = make_build_files("App-iOS-Res", ["AppResources/Assets.xcassets"])

    # Framework/StaticLib link build files
    def make_prod_link(target_tag: str, prod_id: str, prod_name: str):
        bf_id = oid(f"link::{target_tag}::{prod_id}")
        build_files_section.append(
            f"\t\t{bf_id} /* {prod_name} in Frameworks */ = {{isa = PBXBuildFile; fileRef = {prod_id} /* {prod_name} */; }};"
        )
        return (bf_id, prod_name)

    link_macos_core = make_prod_link("App-macOS", prod_core_macos, "libOpenCodeRemoteCore_macOS.a")
    link_macos_ui = make_prod_link("App-macOS", prod_ui_macos, "libOpenCodeRemoteUI_macOS.a")
    link_ios_core = make_prod_link("App-iOS", prod_core_ios, "libOpenCodeRemoteCore_iOS.a")
    link_ios_ui = make_prod_link("App-iOS", prod_ui_ios, "libOpenCodeRemoteUI_iOS.a")

    # Groups
    groups = build_group_tree(all_swift + [e[0] for e in extra_files], file_ref_ids)
    main_group_id = oid("group::__MAIN__")
    products_group_id = oid("group::__PRODUCTS__")

    groups_section = []
    top_children = []
    for top_dir in ["Sources", "AppResources", "Tests"]:
        if top_dir in groups:
            top_children.append(f"{groups[top_dir]['id']} /* {top_dir} */")
    top_children.append(f"{products_group_id} /* Products */")

    groups_section.append(
        f"\t\t{main_group_id} = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
        + "\n".join(f"\t\t\t\t{c}," for c in top_children)
        + "\n\t\t\t);\n\t\t\tsourceTree = \"<group>\";\n\t\t};"
    )
    groups_section.append(
        f"\t\t{products_group_id} /* Products */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
        + "\n".join(f"\t\t\t\t{pid} /* {pname} */," for pid, pname, _ in products)
        + "\n\t\t\t);\n\t\t\tname = Products;\n\t\t\tsourceTree = \"<group>\";\n\t\t};"
    )

    for gpath in sorted(groups.keys()):
        g = groups[gpath]
        children = []
        for sub in sorted(g["subdirs"]):
            sg = groups[sub]
            children.append(f"{sg['id']} /* {sg['name']} */")
        for fp in sorted(g["files"]):
            fn = os.path.basename(fp)
            children.append(f"{file_ref_ids[fp]} /* {fn} */")
        groups_section.append(
            f"\t\t{g['id']} /* {g['name']} */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
            + "\n".join(f"\t\t\t\t{c}," for c in children)
            + f"\n\t\t\t);\n\t\t\tname = {q(g['name'])};\n\t\t\tsourceTree = \"<group>\";\n\t\t}};"
        )

    # Phases
    sources_phases = []
    frameworks_phases = []
    resources_phases = []

    def add_sources_phase(tag: str, bfs):
        ph_id = oid(f"phase::sources::{tag}")
        sources_phases.append(
            f"\t\t{ph_id} /* Sources */ = {{\n\t\t\tisa = PBXSourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n"
            + "\n".join(f"\t\t\t\t{bid} /* {bname} in Sources */," for bid, bname in bfs)
            + "\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};"
        )
        return ph_id

    def add_frameworks_phase(tag: str, bfs):
        ph_id = oid(f"phase::frameworks::{tag}")
        frameworks_phases.append(
            f"\t\t{ph_id} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n"
            + "\n".join(f"\t\t\t\t{bid} /* {bname} in Frameworks */," for bid, bname in bfs)
            + "\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};"
        )
        return ph_id

    def add_resources_phase(tag: str, bfs):
        ph_id = oid(f"phase::resources::{tag}")
        resources_phases.append(
            f"\t\t{ph_id} /* Resources */ = {{\n\t\t\tisa = PBXResourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n"
            + "\n".join(f"\t\t\t\t{bid} /* {bname} in Resources */," for bid, bname in bfs)
            + "\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};"
        )
        return ph_id

    sp_core_mac = add_sources_phase("Core-macOS", bf_core_macos)
    sp_ui_mac = add_sources_phase("UI-macOS", bf_ui_macos)
    sp_app_mac = add_sources_phase("App-macOS", bf_app_macos_src)
    fp_app_mac = add_frameworks_phase("App-macOS", [link_macos_core, link_macos_ui])
    rp_app_mac = add_resources_phase("App-macOS", bf_app_macos_res)

    sp_core_ios = add_sources_phase("Core-iOS", bf_core_ios)
    sp_ui_ios = add_sources_phase("UI-iOS", bf_ui_ios)
    sp_app_ios = add_sources_phase("App-iOS", bf_app_ios_src)
    fp_app_ios = add_frameworks_phase("App-iOS", [link_ios_core, link_ios_ui])
    rp_app_ios = add_resources_phase("App-iOS", bf_app_ios_res)

    # Targets & Dependencies
    project_id = oid("project::OpenCodeRemote")
    t_core_mac = oid("target::OpenCodeRemoteCore-macOS")
    t_ui_mac = oid("target::OpenCodeRemoteUI-macOS")
    t_app_mac = oid("target::OpenCodeRemote-macOS")
    t_core_ios = oid("target::OpenCodeRemoteCore-iOS")
    t_ui_ios = oid("target::OpenCodeRemoteUI-iOS")
    t_app_ios = oid("target::OpenCodeRemote-iOS")

    proxies_section = []
    deps_section = []

    def make_dep(from_tag: str, to_target_id: str, to_name: str):
        px_id = oid(f"proxy::{from_tag}->{to_name}")
        dp_id = oid(f"dep::{from_tag}->{to_name}")
        proxies_section.append(
            f"\t\t{px_id} /* PBXContainerItemProxy */ = {{\n\t\t\tisa = PBXContainerItemProxy;\n\t\t\tcontainerPortal = {project_id} /* Project object */;\n\t\t\tproxyType = 1;\n\t\t\tremoteGlobalIDString = {to_target_id};\n\t\t\tremoteInfo = {q(to_name)};\n\t\t}};"
        )
        deps_section.append(
            f"\t\t{dp_id} /* PBXTargetDependency */ = {{\n\t\t\tisa = PBXTargetDependency;\n\t\t\ttarget = {to_target_id} /* {to_name} */;\n\t\t\ttargetProxy = {px_id} /* PBXContainerItemProxy */;\n\t\t}};"
        )
        return dp_id

    dep_ui_mac_on_core = make_dep("UI-mac", t_core_mac, "OpenCodeRemoteCore-macOS")
    dep_app_mac_on_core = make_dep("App-mac", t_core_mac, "OpenCodeRemoteCore-macOS")
    dep_app_mac_on_ui = make_dep("App-mac", t_ui_mac, "OpenCodeRemoteUI-macOS")

    dep_ui_ios_on_core = make_dep("UI-ios", t_core_ios, "OpenCodeRemoteCore-iOS")
    dep_app_ios_on_core = make_dep("App-ios", t_core_ios, "OpenCodeRemoteCore-iOS")
    dep_app_ios_on_ui = make_dep("App-ios", t_ui_ios, "OpenCodeRemoteUI-iOS")

    # Build Configurations
    configs_section = []
    config_lists_section = []

    def add_config_pair(tag: str, debug_settings: dict, release_settings: dict):
        dbg_id = oid(f"cfg::Debug::{tag}")
        rel_id = oid(f"cfg::Release::{tag}")
        lst_id = oid(f"cfglist::{tag}")

        def fmt_settings(d: dict):
            return "\n".join(f"\t\t\t\t{k} = {q(v)};" for k, v in sorted(d.items()))

        configs_section.append(
            f"\t\t{dbg_id} /* Debug */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{fmt_settings(debug_settings)}\n\t\t\t}};\n\t\t\tname = Debug;\n\t\t}};"
        )
        configs_section.append(
            f"\t\t{rel_id} /* Release */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{fmt_settings(release_settings)}\n\t\t\t}};\n\t\t\tname = Release;\n\t\t}};"
        )
        config_lists_section.append(
            f"\t\t{lst_id} /* Build configuration list for {tag} */ = {{\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t{dbg_id} /* Debug */,\n\t\t\t\t{rel_id} /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};"
        )
        return lst_id

    proj_common = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "COPY_PHASE_STRIP": "NO",
        "CURRENT_PROJECT_VERSION": "3",
        "MARKETING_VERSION": "1.0.0",
        "SWIFT_VERSION": "5.0",
    }
    proj_dbg = dict(proj_common, **{
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "ENABLE_TESTABILITY": "YES",
        "GCC_OPTIMIZATION_LEVEL": "0",
        "ONLY_ACTIVE_ARCH": "YES",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    })
    proj_rel = dict(proj_common, **{
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "ENABLE_NS_ASSERTIONS": "NO",
        "SWIFT_COMPILATION_MODE": "wholemodule",
        "SWIFT_OPTIMIZATION_LEVEL": "-O",
    })
    cl_project = add_config_pair("PBXProject", proj_dbg, proj_rel)

    core_mac_s = {
        "DEFINES_MODULE": "YES",
        "MACOSX_DEPLOYMENT_TARGET": "13.0",
        "PRODUCT_MODULE_NAME": "OpenCodeRemoteCore",
        "PRODUCT_NAME": "OpenCodeRemoteCore_macOS",
        "SDKROOT": "macosx",
        "SKIP_INSTALL": "YES",
    }
    cl_core_mac = add_config_pair("OpenCodeRemoteCore-macOS", core_mac_s, core_mac_s)

    ui_mac_s = {
        "DEFINES_MODULE": "YES",
        "MACOSX_DEPLOYMENT_TARGET": "13.0",
        "PRODUCT_MODULE_NAME": "OpenCodeRemoteUI",
        "PRODUCT_NAME": "OpenCodeRemoteUI_macOS",
        "SDKROOT": "macosx",
        "SKIP_INSTALL": "YES",
    }
    cl_ui_mac = add_config_pair("OpenCodeRemoteUI-macOS", ui_mac_s, ui_mac_s)

    app_mac_s = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_ENTITLEMENTS": "AppResources/OpenCodeRemote-macOS.entitlements",
        "CODE_SIGN_IDENTITY": "-",
        "CODE_SIGN_STYLE": "Automatic",
        "COMBINE_HIDPI_IMAGES": "YES",
        "INFOPLIST_FILE": "AppResources/macOS-Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/../Frameworks",
        "MACOSX_DEPLOYMENT_TARGET": "13.0",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.hang.OpenCodeRemote",
        "PRODUCT_MODULE_NAME": "OpenCodeRemoteApp",
        "PRODUCT_NAME": "OpenCode Remote",
        "SDKROOT": "macosx",
    }
    cl_app_mac = add_config_pair("OpenCodeRemote-macOS", app_mac_s, app_mac_s)

    core_ios_s = {
        "DEFINES_MODULE": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": "16.0",
        "PRODUCT_MODULE_NAME": "OpenCodeRemoteCore",
        "PRODUCT_NAME": "OpenCodeRemoteCore_iOS",
        "SDKROOT": "iphoneos",
        "SKIP_INSTALL": "YES",
        "TARGETED_DEVICE_FAMILY": "1,2",
    }
    cl_core_ios = add_config_pair("OpenCodeRemoteCore-iOS", core_ios_s, core_ios_s)

    ui_ios_s = {
        "DEFINES_MODULE": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": "16.0",
        "PRODUCT_MODULE_NAME": "OpenCodeRemoteUI",
        "PRODUCT_NAME": "OpenCodeRemoteUI_iOS",
        "SDKROOT": "iphoneos",
        "SKIP_INSTALL": "YES",
        "TARGETED_DEVICE_FAMILY": "1,2",
    }
    cl_ui_ios = add_config_pair("OpenCodeRemoteUI-iOS", ui_ios_s, ui_ios_s)

    app_ios_s = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_STYLE": "Automatic",
        "INFOPLIST_FILE": "AppResources/iOS-Info.plist",
        "IPHONEOS_DEPLOYMENT_TARGET": "16.0",
        "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.hang.OpenCodeRemote.ios",
        "PRODUCT_MODULE_NAME": "OpenCodeRemoteApp",
        "PRODUCT_NAME": "OpenCode Remote",
        "SDKROOT": "iphoneos",
        "TARGETED_DEVICE_FAMILY": "1,2",
    }
    cl_app_ios = add_config_pair("OpenCodeRemote-iOS", app_ios_s, app_ios_s)

    def fmt_target(tid, name, cl_id, phases, deps, prod_id, prod_name, prod_type):
        return (
            f"\t\t{tid} /* {name} */ = {{\n"
            f"\t\t\tisa = PBXNativeTarget;\n"
            f"\t\t\tbuildConfigurationList = {cl_id};\n"
            f"\t\t\tbuildPhases = (\n"
            + "\n".join(f"\t\t\t\t{p}," for p in phases)
            + "\n\t\t\t);\n"
            f"\t\t\tbuildRules = (\n\t\t\t);\n"
            f"\t\t\tdependencies = (\n"
            + "\n".join(f"\t\t\t\t{d}," for d in deps)
            + "\n\t\t\t);\n"
            f"\t\t\tname = {q(name)};\n"
            f"\t\t\tproductName = {q(name)};\n"
            f"\t\t\tproductReference = {prod_id} /* {prod_name} */;\n"
            f"\t\t\tproductType = {q(prod_type)};\n"
            f"\t\t}};"
        )

    targets_section = [
        fmt_target(t_core_mac, "OpenCodeRemoteCore-macOS", cl_core_mac, [sp_core_mac], [], prod_core_macos, "libOpenCodeRemoteCore_macOS.a", "com.apple.product-type.library.static"),
        fmt_target(t_ui_mac, "OpenCodeRemoteUI-macOS", cl_ui_mac, [sp_ui_mac], [dep_ui_mac_on_core], prod_ui_macos, "libOpenCodeRemoteUI_macOS.a", "com.apple.product-type.library.static"),
        fmt_target(t_app_mac, "OpenCodeRemote-macOS", cl_app_mac, [sp_app_mac, fp_app_mac, rp_app_mac], [dep_app_mac_on_core, dep_app_mac_on_ui], prod_app_macos, "OpenCode Remote.app", "com.apple.product-type.application"),
        fmt_target(t_core_ios, "OpenCodeRemoteCore-iOS", cl_core_ios, [sp_core_ios], [], prod_core_ios, "libOpenCodeRemoteCore_iOS.a", "com.apple.product-type.library.static"),
        fmt_target(t_ui_ios, "OpenCodeRemoteUI-iOS", cl_ui_ios, [sp_ui_ios], [dep_ui_ios_on_core], prod_ui_ios, "libOpenCodeRemoteUI_iOS.a", "com.apple.product-type.library.static"),
        fmt_target(t_app_ios, "OpenCodeRemote-iOS", cl_app_ios, [sp_app_ios, fp_app_ios, rp_app_ios], [dep_app_ios_on_core, dep_app_ios_on_ui], prod_app_ios, "OpenCode Remote.app", "com.apple.product-type.application"),
    ]

    pbxproj = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 56;
	objects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_files_section)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
{chr(10).join(proxies_section)}
/* End PBXContainerItemProxy section */

/* Begin PBXFileReference section */
{chr(10).join(file_refs_section)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
{chr(10).join(frameworks_phases)}
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
{chr(10).join(groups_section)}
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
{chr(10).join(targets_section)}
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{project_id} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1430;
				LastUpgradeCheck = 1430;
				TargetAttributes = {{
					{t_app_mac} = {{
						CreatedOnToolsVersion = 14.3;
					}};
					{t_app_ios} = {{
						CreatedOnToolsVersion = 14.3;
					}};
				}};
			}};
			buildConfigurationList = {cl_project};
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = zh_CN;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				zh_CN,
				Base,
			);
			mainGroup = {main_group_id};
			productRefGroup = {products_group_id} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{t_app_mac} /* OpenCodeRemote-macOS */,
				{t_app_ios} /* OpenCodeRemote-iOS */,
				{t_core_mac} /* OpenCodeRemoteCore-macOS */,
				{t_ui_mac} /* OpenCodeRemoteUI-macOS */,
				{t_core_ios} /* OpenCodeRemoteCore-iOS */,
				{t_ui_ios} /* OpenCodeRemoteUI-iOS */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
{chr(10).join(resources_phases)}
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
{chr(10).join(sources_phases)}
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
{chr(10).join(deps_section)}
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
{chr(10).join(configs_section)}
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
{chr(10).join(config_lists_section)}
/* End XCConfigurationList section */
	}};
	rootObject = {project_id} /* Project object */;
}}
"""

    SCHEMES_DIR.mkdir(parents=True, exist_ok=True)
    (XCODEPROJ / "project.pbxproj").write_text(pbxproj, encoding="utf-8")

    def write_scheme(scheme_name: str, target_id: str):
        xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1430"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_id}"
               BuildableName = "OpenCode Remote.app"
               BlueprintName = "{scheme_name}"
               ReferencedContainer = "container:OpenCodeRemote.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "OpenCode Remote.app"
            BlueprintName = "{scheme_name}"
            ReferencedContainer = "container:OpenCodeRemote.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "OpenCode Remote.app"
            BlueprintName = "{scheme_name}"
            ReferencedContainer = "container:OpenCodeRemote.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
        (SCHEMES_DIR / f"{scheme_name}.xcscheme").write_text(xml, encoding="utf-8")

    write_scheme("OpenCodeRemote-macOS", t_app_mac)
    write_scheme("OpenCodeRemote-iOS", t_app_ios)
    print(f"Generated {XCODEPROJ} with schemes OpenCodeRemote-macOS and OpenCodeRemote-iOS")


if __name__ == "__main__":
    main()
