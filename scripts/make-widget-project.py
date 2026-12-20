#!/usr/bin/env python3
"""Generate the native Xcode host + WidgetKit extension project, without dependencies."""
from pathlib import Path
import hashlib, json, plistlib
root = Path(__file__).resolve().parents[1]
objects = {}
def add(key, isa, **fields):
    ident = hashlib.sha1(key.encode()).hexdigest()[:24].upper()
    objects[ident] = dict(isa=isa, **fields)
    return ident
def ref(path, typ):
    return add('ref:'+path, 'PBXFileReference', lastKnownFileType=typ, path=path, sourceTree='<group>')
def phase(key, isa, files, **extra):
    return add(key, isa, buildActionMask=2147483647, files=files, runOnlyForDeploymentPostprocessing=0, **extra)
appProduct=add('product:app','PBXFileReference',explicitFileType='wrapper.application',includeInIndex=0,path='SimpleNotes.app',sourceTree='BUILT_PRODUCTS_DIR')
widgetProduct=add('product:widget','PBXFileReference',explicitFileType='wrapper.app-extension',includeInIndex=0,path='SimpleNotesDateBoard.appex',sourceTree='BUILT_PRODUCTS_DIR')
dayProduct=add('product:day','PBXFileReference',explicitFileType='wrapper.app-extension',includeInIndex=0,path='SimpleNotesDayPlan.appex',sourceTree='BUILT_PRODUCTS_DIR')
sources=[]; sourceRefs=[]
for p in sorted((root/'Sources').rglob('*.swift')):
    f=ref(str(p.relative_to(root)),'sourcecode.swift'); sourceRefs.append(f)
    sources.append(add('build:'+str(p),'PBXBuildFile',fileRef=f))
widgetRef=ref('Widgets/DateBoardWidget.swift','sourcecode.swift')
widgetSource=add('build:widget','PBXBuildFile',fileRef=widgetRef)
daySource=add('build:day','PBXBuildFile',fileRef=widgetRef)
carryRef=ref('Sources/SimpleNotes/DayPlanCarry.swift','sourcecode.swift')
dayCarry=add('build:dayCarry','PBXBuildFile',fileRef=carryRef)
dayIntentRef=ref('Sources/SimpleNotes/DayPlanWidgetIntents.swift','sourcecode.swift')
dayIntent=add('build:dayIntent','PBXBuildFile',fileRef=dayIntentRef)
resourceRefs=[]; resources=[]
for p in sorted((root/'Resources').iterdir()):
    if p.name in ('Info.plist', 'AppIcon.icns'): continue
    typ='folder.assetcatalog' if p.suffix=='.xcassets' else 'folder' if p.is_dir() else 'file'
    f=ref(str(p.relative_to(root)),typ); resourceRefs.append(f)
    resources.append(add('resource:'+str(p),'PBXBuildFile',fileRef=f))
productGroup=add('products','PBXGroup',children=[appProduct,widgetProduct,dayProduct],name='Products',sourceTree='<group>')
mainGroup=add('mainGroup','PBXGroup',children=sourceRefs+[widgetRef]+resourceRefs+[productGroup],sourceTree='<group>')
projectID=hashlib.sha1(b'project').hexdigest()[:24].upper()
appID=hashlib.sha1(b'app').hexdigest()[:24].upper()
widgetID=hashlib.sha1(b'widget').hexdigest()[:24].upper()
dayID=hashlib.sha1(b'day').hexdigest()[:24].upper()
proxy=add('proxy','PBXContainerItemProxy',containerPortal=projectID,proxyType=1,remoteGlobalIDString=widgetID,remoteInfo='SimpleNotesDateBoard')
dep=add('dependency','PBXTargetDependency',target=widgetID,targetProxy=proxy)
embed=add('embed:widget','PBXBuildFile',fileRef=widgetProduct,settings={'ATTRIBUTES':['RemoveHeadersOnCopy']})
dayProxy=add('dayProxy','PBXContainerItemProxy',containerPortal=projectID,proxyType=1,remoteGlobalIDString=dayID,remoteInfo='SimpleNotesDayPlan')
dayDep=add('dayDependency','PBXTargetDependency',target=dayID,targetProxy=dayProxy)
dayEmbed=add('embed:day','PBXBuildFile',fileRef=dayProduct,settings={'ATTRIBUTES':['RemoveHeadersOnCopy']})
embedPhase=phase('embed','PBXCopyFilesBuildPhase',[embed,dayEmbed],dstPath='',dstSubfolderSpec=13,name='Embed App Extensions')
common={'SDKROOT':'macosx','SWIFT_VERSION':'5.0','CODE_SIGN_STYLE':'Automatic','CLANG_ENABLE_MODULES':'YES','MACOSX_DEPLOYMENT_TARGET':'14.0'}
def configs(key, settings):
    result=[]
    for name in ['Debug','Release']:
        config=dict(common,**settings)
        config['SWIFT_OPTIMIZATION_LEVEL']='-Onone' if name=='Debug' else '-O'
        result.append(add(key+name,'XCBuildConfiguration',buildSettings=config,name=name))
    return add(key+'List','XCConfigurationList',buildConfigurations=result,defaultConfigurationIsVisible=0,defaultConfigurationName='Release')
appConfigs=configs('app',{'PRODUCT_NAME':'SimpleNotes','PRODUCT_BUNDLE_IDENTIFIER':'io.github.kip0vv.SimpleNotes','INFOPLIST_FILE':'Widgets/HostInfo.plist','ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon','MACOSX_DEPLOYMENT_TARGET':'13.0','CODE_SIGN_ENTITLEMENTS':'Widgets/SimpleNotes.entitlements','ENABLE_HARDENED_RUNTIME':'YES'})
widgetConfigs=configs('widget',{'PRODUCT_NAME':'SimpleNotesDateBoard','PRODUCT_BUNDLE_IDENTIFIER':'io.github.kip0vv.SimpleNotes.DateBoardWidget','INFOPLIST_FILE':'Widgets/Info.plist','CODE_SIGN_ENTITLEMENTS':'Widgets/Widget.entitlements','SKIP_INSTALL':'YES','APPLICATION_EXTENSION_API_ONLY':'YES','ENABLE_HARDENED_RUNTIME':'YES'})
dayConfigs=configs('day',{'PRODUCT_NAME':'SimpleNotesDayPlan','PRODUCT_BUNDLE_IDENTIFIER':'io.github.kip0vv.SimpleNotes.DayPlanWidget','INFOPLIST_FILE':'Widgets/DayPlanInfo.plist','CODE_SIGN_ENTITLEMENTS':'Widgets/Widget.entitlements','SKIP_INSTALL':'YES','APPLICATION_EXTENSION_API_ONLY':'YES','ENABLE_HARDENED_RUNTIME':'YES','SWIFT_ACTIVE_COMPILATION_CONDITIONS':'$(inherited) DAY_PLAN_EXTENSION'})
projectConfigs=configs('project',{})
objects[appID]=dict(isa='PBXNativeTarget',buildConfigurationList=appConfigs,buildPhases=[phase('appSources','PBXSourcesBuildPhase',sources),phase('appResources','PBXResourcesBuildPhase',resources),phase('appFrameworks','PBXFrameworksBuildPhase',[]),embedPhase],buildRules=[],dependencies=[dep,dayDep],name='SimpleNotes',productName='SimpleNotes',productReference=appProduct,productType='com.apple.product-type.application')
objects[widgetID]=dict(isa='PBXNativeTarget',buildConfigurationList=widgetConfigs,buildPhases=[phase('widgetSources','PBXSourcesBuildPhase',[widgetSource]),phase('widgetFrameworks','PBXFrameworksBuildPhase',[])],buildRules=[],dependencies=[],name='SimpleNotesDateBoard',productName='SimpleNotesDateBoard',productReference=widgetProduct,productType='com.apple.product-type.app-extension')
objects[dayID]=dict(isa='PBXNativeTarget',buildConfigurationList=dayConfigs,buildPhases=[phase('daySources','PBXSourcesBuildPhase',[daySource,dayCarry,dayIntent]),phase('dayFrameworks','PBXFrameworksBuildPhase',[])],buildRules=[],dependencies=[],name='SimpleNotesDayPlan',productName='SimpleNotesDayPlan',productReference=dayProduct,productType='com.apple.product-type.app-extension')
objects[projectID]=dict(isa='PBXProject',attributes={'LastUpgradeCheck':'1600'},buildConfigurationList=projectConfigs,compatibilityVersion='Xcode 14.0',developmentRegion='ru',hasScannedForEncodings=0,knownRegions=['ru','en','Base'],mainGroup=mainGroup,productRefGroup=productGroup,projectDirPath='',projectRoot='',targets=[appID,widgetID,dayID])
def encode(x):
    if isinstance(x,dict): return '{\n'+'\n'.join(json.dumps(str(k))+ ' = '+encode(v)+';' for k,v in x.items())+'\n}'
    if isinstance(x,list):return '('+', '.join(encode(v) for v in x)+')'
    if isinstance(x,int):return str(x)
    return json.dumps(x,ensure_ascii=False)
project=root/'SimpleNotes.xcodeproj';project.mkdir(exist_ok=True)
(project/'project.pbxproj').write_text('// !$*UTF8*$!\n'+encode(dict(archiveVersion=1,classes={},objectVersion=56,objects=objects,rootObject=projectID)))
hostInfo=plistlib.loads((root/'Resources/Info.plist').read_bytes())
hostInfo['SimpleNotesAppGroup']='$(DEVELOPMENT_TEAM).io.github.kip0vv.SimpleNotes'
with (root/'Widgets/HostInfo.plist').open('wb') as f:plistlib.dump(hostInfo,f)
info={'CFBundleDisplayName':'Полотно дат','CFBundleExecutable':'$(EXECUTABLE_NAME)','CFBundleIdentifier':'$(PRODUCT_BUNDLE_IDENTIFIER)','CFBundleName':'$(PRODUCT_NAME)','CFBundlePackageType':'XPC!','CFBundleShortVersionString':hostInfo['CFBundleShortVersionString'],'CFBundleVersion':hostInfo['CFBundleVersion'],'SimpleNotesAppGroup':'$(DEVELOPMENT_TEAM).io.github.kip0vv.SimpleNotes','NSExtension':{'NSExtensionPointIdentifier':'com.apple.widgetkit-extension'}}
with (root/'Widgets/Info.plist').open('wb') as f:plistlib.dump(info,f)
with (root/'Widgets/DayPlanInfo.plist').open('wb') as f:plistlib.dump(dict(info, CFBundleDisplayName='План на день'),f)
with (root/'Widgets/Widget.entitlements').open('wb') as f:plistlib.dump({'com.apple.security.app-sandbox':True,'com.apple.security.application-groups':['$(TeamIdentifierPrefix)io.github.kip0vv.SimpleNotes']},f)
with (root/'Widgets/SimpleNotes.entitlements').open('wb') as f:plistlib.dump({'com.apple.security.application-groups':['$(TeamIdentifierPrefix)io.github.kip0vv.SimpleNotes']},f)
print(project)
