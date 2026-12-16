"""Private LAN-only QA. Requires Civ6LowLoad and its local seat lease."""
import sys,shutil,sqlite3,os
from pathlib import Path
from contextlib import closing
import tempfile
root=Path(__file__).resolve().parents[1]
if len(sys.argv)!=3 or sys.argv[2] not in ('found','missing'):
    raise SystemExit('lan_csf_check.py STAGING_DIRECTORY found|missing')
src=Path(sys.argv[1]).resolve()
ll=root.parents[2]/'Civ6LowLoad'
sys.path.insert(0,str(ll))
os.chdir(ll)
import twins
guid='fd9e620c-0af1-4263-b449-e214f441eaee'
def stage(db,target,mods):
    tmp=(root.parents[4]/'tmp').resolve()
    if (mods!=[guid] or not db.resolve().is_relative_to(tmp) or
        not target.resolve().is_relative_to(tmp) or db.stat().st_nlink!=1 or
        db.resolve()!=db or target.resolve()!=target):
        raise ValueError('requires isolated profiles')
    dest=target/'CityStateFounder'
    shutil.copytree(src,dest)
    for rel in ('CityStateFounder.modinfo','Config/CSF_GameCores.sql'):
        f=dest/rel
        if b'DE55664B-313E-451F-9488-23F168359B9D' not in f.read_bytes(): raise ValueError(rel)
        f.write_bytes(f.read_bytes().replace(b'DE55664B-313E-451F-9488-23F168359B9D',guid.upper().encode()))
    with closing(sqlite3.connect(db)) as c,c:
        row=c.execute("insert into ScannedFiles(Path,LastWriteTime) values(?,0)",((dest/'CityStateFounder.modinfo').as_posix(),)).lastrowid
        c.execute("insert into Mods(ScannedFileRowId,ModId,Version) values(?,?,120)",(row,guid))
    return twins.pr.fixture_group(db,mods)
twins.enable_selected=stage
if any(x.is_symlink() or x.is_junction() for x in src.rglob('*')):
    raise ValueError('linked deployment')
with tempfile.TemporaryDirectory() as td:
    opts=['--lan-sync','--plugin','--loader','1.5.5','--mod',guid,'--quiet-lobby']
    if sys.argv[2]=='found':
        for role in ('core','view'):
            shutil.copyfile(root/'tools'/('lan_csf_'+role+'.lua'),Path(td)/(role+'.lua'))
        opts.extend(['--lan-scenario',td])
    else:
        opts.extend(['--gamecore-off','B','--lan-check',str(root/'tools/lan_csf_missing.lua')])
    sys.exit(twins.run(twins.parse(opts)))
