#!/usr/bin/env python3
"""Generates AgentMac.xcodeproj (Xcode 16+ synchronized folders: new files are picked up automatically)."""
import os, hashlib
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def uid(s): return hashlib.md5(s.encode()).hexdigest()[:24].upper()
APP_DIRS = "App Core Domain Agent Intelligence Retrieval Automation Tools Permissions Memory Data Features DesignSystem Resources".split()
targets = [
  dict(name="AgentMac", dirs=APP_DIRS, type="application", ext="app", bid="dev.agentmac.AgentMac", deps=[]),
  dict(name="AgentMacTests", dirs=["AgentMacTests"], type="bundle.unit-test", ext="xctest", bid="dev.agentmac.AgentMacTests", deps=["AgentMac"]),
  dict(name="AgentMacUITests", dirs=["AgentMacUITests"], type="bundle.ui-testing", ext="xctest", bid="dev.agentmac.AgentMacUITests", deps=["AgentMac"]),
  dict(name="AXFixture", dirs=["AXFixture"], type="application", ext="app", bid="dev.agentmac.AXFixture", deps=[]),
]
packages = [  # url, exact version, products (all linked into AgentMac)
  ("https://github.com/ml-explore/mlx-swift-lm", "2.31.3", ["MLXLLM", "MLXVLM", "MLXLMCommon", "MLXEmbedders"]),
  ("https://github.com/huggingface/swift-transformers", "1.2.1", ["Transformers"]),
  ("https://github.com/argmaxinc/WhisperKit", "1.1.1", ["WhisperKit"]),
]
common = {"SDKROOT":"macosx","MACOSX_DEPLOYMENT_TARGET":"26.0","SWIFT_VERSION":"6.0","SWIFT_STRICT_CONCURRENCY":"complete",
  "ARCHS":"arm64","CLANG_ENABLE_MODULES":"YES","ALWAYS_SEARCH_USER_PATHS":"NO","CODE_SIGN_IDENTITY":"-","CODE_SIGN_STYLE":"Manual"}
O = []
def q(v):
  if isinstance(v,(list,tuple)): return "(" + ",".join(q(x) for x in v) + ")"
  if isinstance(v,dict): return "{" + "".join(f"{q(k)} = {q(x)};" for k,x in v.items()) + "}"
  return '"' + str(v).replace('\\','\\\\').replace('"','\\"') + '"'
def obj(key, **kw):
  O.append(f"{uid(key)} = {q(kw)};"); return uid(key)
def configs(key, settings):
  ids=[]
  for c in ["Debug","Release"]:
    s=dict(settings)
    if c=="Debug": s.update({"SWIFT_OPTIMIZATION_LEVEL":"-Onone","ONLY_ACTIVE_ARCH":"YES","ENABLE_TESTABILITY":"YES","DEBUG_INFORMATION_FORMAT":"dwarf","SWIFT_ACTIVE_COMPILATION_CONDITIONS":"DEBUG"})
    else: s.update({"SWIFT_COMPILATION_MODE":"wholemodule"})
    ids.append(obj(f"cfg{key}{c}", isa="XCBuildConfiguration", name=c, buildSettings=s))
  return obj(f"cfglist{key}", isa="XCConfigurationList", buildConfigurations=ids, defaultConfigurationName="Release")
pkgrefs=[]; products={}
for url,ver,prods in packages:
  r=obj("pkg"+url, isa="XCRemoteSwiftPackageReference", repositoryURL=url, requirement={"kind":"exactVersion","version":ver}); pkgrefs.append(r)
  for p in prods: products[p]=obj("prod"+p, isa="XCSwiftPackageProductDependency", package=r, productName=p)
groups=[]; prodrefs=[]; tids=[]
for t in targets:
  n=t["name"]; gs=[]
  for d in t["dirs"]:
    gs.append(obj("grp"+d, isa="PBXFileSystemSynchronizedRootGroup", path=d, sourceTree="<group>"))
  groups+=gs
  pr=obj("product"+n, isa="PBXFileReference", path=f"{n}.{t['ext']}", sourceTree="BUILT_PRODUCTS_DIR", includeInIndex="0"); prodrefs.append(pr)
  files=[]; pdeps=[]
  if n=="AgentMac":
    for p,i in products.items():
      files.append(obj("bf"+p, isa="PBXBuildFile", productRef=i)); pdeps.append(i)
  phases=[obj("src"+n, isa="PBXSourcesBuildPhase", files=[]), obj("fw"+n, isa="PBXFrameworksBuildPhase", files=files), obj("res"+n, isa="PBXResourcesBuildPhase", files=[])]
  s={"PRODUCT_BUNDLE_IDENTIFIER":t["bid"],"PRODUCT_NAME":"$(TARGET_NAME)","GENERATE_INFOPLIST_FILE":"YES","MARKETING_VERSION":"1.0","CURRENT_PROJECT_VERSION":"1",
     "LD_RUNPATH_SEARCH_PATHS":"$(inherited) @executable_path/../Frameworks @loader_path/../Frameworks"}
  if n=="AgentMac":
    s.update({"INFOPLIST_FILE":"Config/Info.plist","CODE_SIGN_ENTITLEMENTS":"Config/AgentMac.entitlements","ENABLE_HARDENED_RUNTIME":"YES","ASSETCATALOG_COMPILER_APPICON_NAME":"AppIcon"})
  if n=="AgentMacTests":
    s.update({"TEST_HOST":"$(BUILT_PRODUCTS_DIR)/AgentMac.app/Contents/MacOS/AgentMac","BUNDLE_LOADER":"$(TEST_HOST)"})
  if n=="AgentMacUITests": s.update({"TEST_TARGET_NAME":"AgentMac"})
  deps=[]
  for dn in t["deps"]:
    px=obj(f"px{n}{dn}", isa="PBXContainerItemProxy", containerPortal=uid("project"), proxyType="1", remoteGlobalIDString=uid("target"+dn), remoteInfo=dn)
    deps.append(obj(f"dep{n}{dn}", isa="PBXTargetDependency", target=uid("target"+dn), targetProxy=px))
  tids.append(obj("target"+n, isa="PBXNativeTarget", name=n, productName=n, productReference=pr, productType="com.apple.product-type."+t["type"],
    buildConfigurationList=configs(n,s), buildPhases=phases, buildRules=[], dependencies=deps, fileSystemSynchronizedGroups=gs, packageProductDependencies=pdeps))
pg=obj("productsGroup", isa="PBXGroup", children=prodrefs, name="Products", sourceTree="<group>")
mg=obj("mainGroup", isa="PBXGroup", children=groups+[pg], sourceTree="<group>")
obj("project", isa="PBXProject", buildConfigurationList=configs("project",common), mainGroup=mg, productRefGroup=pg, targets=tids,
    packageReferences=pkgrefs, preferredProjectObjectVersion="77", projectDirPath="", projectRoot="", developmentRegion="en", knownRegions=["en","Base"])
os.makedirs(f"{root}/AgentMac.xcodeproj/xcshareddata/xcschemes", exist_ok=True)
open(f"{root}/AgentMac.xcodeproj/project.pbxproj","w").write('// !$*UTF8*$!\n{archiveVersion = 1; classes = {}; objectVersion = 77; rootObject = '+uid("project")+'; objects = {\n'+"\n".join(O)+"\n};}\n")
def ref(n,ext): return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("target"+n)}" BuildableName="{n}.{ext}" BlueprintName="{n}" ReferencedContainer="container:AgentMac.xcodeproj"/>'
def scheme(name, tests):
  t="".join(f'<TestableReference skipped="NO">{ref(x,"xctest")}</TestableReference>' for x in tests)
  app = "AXFixture" if name=="AXFixture" else "AgentMac"
  open(f"{root}/AgentMac.xcodeproj/xcshareddata/xcschemes/{name}.xcscheme","w").write(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme version="1.7"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref(app,"app")}</BuildActionEntry></BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug"><Testables>{t}</Testables></TestAction>
<LaunchAction buildConfiguration="Debug"><BuildableProductRunnable runnableDebuggingMode="0">{ref(app,"app")}</BuildableProductRunnable></LaunchAction>
<ArchiveAction buildConfiguration="Release"/></Scheme>''')
scheme("AgentMac", ["AgentMacTests"]); scheme("AgentMacUI", ["AgentMacUITests"]); scheme("AXFixture", [])
print("ok")
