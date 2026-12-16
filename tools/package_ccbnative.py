"""Build from original CSF files and the centrally reviewed CCBNative fleet."""
import json, sys, shutil, argparse, re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
def build(native,dest):
    import os, subprocess
    snapshot=native/'torelease/fleet-5/CityStateFounder/content/CCBNativeSource'
    for f in snapshot.rglob('*'):
        if f.is_file():
            ref='eefec68aff5f295010987193a0a785bad9b66aa8:'+f.relative_to(snapshot).as_posix()
            if subprocess.check_output(['git','-C',str(native),'show',ref])!=f.read_bytes():
                raise ValueError('Unreviewed framework source: '+str(f))
    os.environ['CIV6_LOADER_SDK']=str(native/'runs/upstream/sdk155/SDK')
    sys.path.insert(0,str(snapshot/'tools'))
    import bundle as b
    name='CityStateFounder'
    fleet=native/'torelease/fleet-5'
    template=fleet/name/'content'
    hashes=b.verify(template,name)
    classic=b.verify(fleet/'CCB经典版/content','CCB经典版')
    if hashes!= {f:classic[f] for f in hashes} or hashes!={
        'Binaries/Win64/'+k:v for k,v in b.SPEC['loader'].items()} | {
        'Binaries/Win64/Plugins/GameCore/CCBNative.dll':'d8cfa0d7696fa27cd372fd76e3c0a8a34cb02320685b58f8daaa85eaadacba82',
        'Binaries/Win64/Plugins/GameCore/CityStateFounder.dll':'8d4567207735121ce3169c7b5535da7a3119ae77c865a7febf8f904acc732b69'}:
        raise ValueError("Review changed native binaries")
    dest.mkdir(parents=True,exist_ok=False)
    b.install_loader(dest)
    for rel in hashes:
        if '/Plugins/' in rel:
            (dest/rel).parent.mkdir(exist_ok=True,parents=True)
            shutil.copyfile(template/rel,dest/rel)
    data=json.loads((template/'BUILD_MANIFEST.json').read_text(encoding='utf8'))
    for rel in [f['path'] for f in data['files']]+['UI/CSF_RoomView.lua','UI/CSF_RoomView.xml']:
        if rel.startswith(('CCBNativeSource/','Binaries/')): continue
        src=ROOT/'src'/rel
        if rel.startswith('Readme/'): src=ROOT/'docs'/Path(rel).name
        if rel=='LICENSE.txt': src=ROOT/'LICENSE'
        if rel in ('THIRD_PARTY_NOTICES.txt','README_TEST.zh-CN.md'): src=template/rel
        output=dest/rel
        output.parent.mkdir(exist_ok=True,parents=True)
        shutil.copyfile(src,output)
    notice=dest/'THIRD_PARTY_NOTICES.txt'
    text=notice.read_text(encoding='utf8')
    text=text[:text.index('CityStateFounder local compatibility')]+"""Upstream Civ6DllLoader 1.5.5, redistributed by permission.
CCBNative by Jianbao233 (GPL-3.0-only), source and license in CCBNativeSource.
https://github.com/Jianbao233/CCBNative
"""+text[text.index('The Loader is not represented'):]
    notice.write_text(text,encoding='utf8')
    readme=dest/'README_TEST.zh-CN.md'
    text=readme.read_text(encoding='utf8').replace('1.1.7','1.2.0').replace('本版移除了','此前已移除').replace('独立双机联机待验收。','联机需全员通过组件检查。')
    readme.write_text(text+'\n'+b.ZH+'\n',encoding='utf8')
    if b.verify(dest,name)!=hashes: raise ValueError("Package changed")
    data.update(version='1.2.0',mod_version=120,runtime_status='EMBEDDED',multiplayer='REQUIRES_ROOM_CONSENSUS')
    data['files']=[dict(path=f.relative_to(dest).as_posix(),bytes=f.stat().st_size,sha256=b.sha(f)) for f in sorted(dest.rglob('*')) if f.is_file()]
    (dest/'BUILD_MANIFEST.json').write_text(json.dumps(data,indent=2)+'\n',encoding='utf8')
    print(dest, len(data['files'])+1)
if __name__=='__main__':
    ap=argparse.ArgumentParser()
    ap.add_argument('dest',type=Path)
    ap.add_argument('--native',type=Path,default=ROOT.parents[2]/'CCB/CCBNative')
    a=ap.parse_args()
    build(a.native,a.dest)
