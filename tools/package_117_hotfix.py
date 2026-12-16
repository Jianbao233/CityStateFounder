"""Repackage the unmodified 1.1.7 gameplay with the shared reviewed DLLs."""
from pathlib import Path
import json,shutil,sys,zipfile
ws,archive,n,stage,out=map(Path,sys.argv[1:])
sys.path.insert(0,str(n/'tools'))
import bundle as b
name='CityStateFounder'
old=ws/'content'
fleet=n/'torelease/fleet-5'
dlls=json.loads((fleet/'verified-modules.json').read_text())
with zipfile.ZipFile(archive) as z:
    assert len(z.namelist())==27 and len([p for p in old.rglob('*') if p.is_file()])==27
    for rel in z.namelist():
        assert z.read(rel)==(old/rel.split('/',1)[1]).read_bytes(),rel
assert b.SPEC['release']=='1.5.5'
assert b.SPEC['clients'][name]==['de55664b-313e-451f-9488-23f168359b9d','founder','native']
stage.mkdir(parents=True,exist_ok=False)
for f in old.rglob('*'):
    if not f.is_file() or f.suffix.lower()=='.dll':continue
    target=stage/f.relative_to(old)
    target.parent.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(f,target)
b.install_loader(stage)
for rel in b.expected(name):
    src=fleet/name/'content'/rel
    assert b.sha(src)==dlls[rel.as_posix()]==b.sha(fleet/'CCB经典版/content'/rel)
    if 'Plugins' in rel.parts:
        (stage/rel).parent.mkdir(exist_ok=True,parents=True)
        shutil.copyfile(src,stage/rel)
    assert b.sha(stage/rel)==dlls[rel.as_posix()]
zh='已随本模组提供公共加载器 Civ6DllLoader 1.5.5（'+b.URL+'），无需单独下载。首次安装或更新后请完全退出游戏并重新启动。'
en='Public Civ6DllLoader 1.5.5 ('+b.URL+') is included. Fully exit and restart the game after installing or updating.'
p=stage/'CityStateFounder.modinfo'
t=p.read_bytes()
for a,c in [('Civ6DllLoader.winmm.runtime.dll','Civ6DllLoader.runtime.dll'),('<File>Binaries/Win64/Plugins/GameCore/CityStateFounder.dll</File>','<File>Binaries/Win64/Plugins/GameCore/CCBNative.dll</File>\n    <File>Binaries/Win64/Plugins/GameCore/CityStateFounder.dll</File>'),('Includes the shared native DLL Loader and a Windows Gathering Storm plugin. First use installs its runtime and requires a restart.','Includes the Windows Gathering Storm plugin. '+en),('内置公共 DLL 加载器及 Windows 风云变幻插件，首次安装运行时后需要重启；','内置 Windows 风云变幻插件。'+zh)]:
    assert t.count(a.encode())==1
    t=t.replace(a.encode(),c.encode())
p.write_bytes(t)
assert b'version="117"' in t and t.count(b'v1.1.7')==2
p=stage/'THIRD_PARTY_NOTICES.txt'
t=p.read_text(encoding='utf8')
p.write_text(t[:t.index('CityStateFounder local compatibility')].replace('v1.1.4 third-party','v1.1.7 third-party')+'Upstream Civ6DllLoader 1.5.5, bundled with permission.\nCCBNative (GPL-3.0-only) by Jianbao233. See CCBNativeSource for source and license.\nhttps://github.com/Jianbao233/CCBNative\n'+t[t.index('The Loader is not represented'):],encoding='utf8')
p=stage/'README_TEST.zh-CN.md'
p.write_bytes(p.read_bytes()+('\n'+zh+'\n').encode())
p=stage/'BUILD_MANIFEST.json'
d=json.loads(p.read_text())
assert d['version']=='1.1.7' and d['mod_version']==117
d.pop('loader_report_sha256',None)
d.update(runtime='Civ6DllLoader/1.5.5',native_plugin_version='1.1.4.1',runtime_status='EMBEDDED')
d['files']=[dict(path=f.relative_to(stage).as_posix(),bytes=f.stat().st_size,sha256=b.sha(f)) for f in sorted(stage.rglob('*')) if f.is_file() and f!=p]
p.write_text(json.dumps(d,indent=2)+'\n')
print(b.verify(stage,name))
out.mkdir(exist_ok=False)
shutil.copytree(stage,out/'content')
for f in ('image.png','mod_id.txt'):shutil.copyfile(ws/f,out/f)
cfg=json.loads((ws/'workshop.json').read_text(encoding='utf-8-sig'))
assert cfg['visibility']=='public' and (ws/'mod_id.txt').read_text(encoding='utf-8-sig').strip()=='3808178854'
for item,notice in [(cfg,en),(cfg['localizations'][0],zh)]:
    assert '1.1.7' in item['title']
    item['description']=notice+'\n\n'+item['description'].replace('Civ6DllLoader 1.0.7','Civ6DllLoader 1.5.5')
    item['changeNote']='v1.1.7 '+notice
cfg['source']['staging']=str(stage.resolve())
cfg['contentAllow']+=['CCBNativeSource/README.md','CCBNativeSource/AGENTS.md']+[f.as_posix() for f in sorted(b.expected(name))]
(out/'workshop.json').write_text(json.dumps(cfg,ensure_ascii=False,indent=2),encoding='utf8')
