"""Exercise the actual room protocol with independent Lua VMs."""
from pathlib import Path
from lupa import LuaRuntime
root=Path(__file__).resolve().parents[1]/'src'
code=(root/'Lua/CSF_Gameplay.lua').read_text(encoding='utf8')
room=code[code.index('local function CSF_LocalBridge'):code.index('-- End CSF room protocol')]
def seat(mode='true'):
    vm=LuaRuntime()
    vm.execute("""
    print=function() end
    local store={}
    Game={GetProperty=function(_,k)return store[k]end,SetProperty=function(_,k,v)store[k]=v end}
    ExposedMembers={}
    GameEvents={CSF_RoomReport={Add=function(f) vote=f end},OnGameTurnStarted={Add=function(f) turn=f end}}
    PlayerManager={GetAliveMajorIDs=function() return {1,0,2} end}
    human=true
    Players={[0]={IsHuman=function()return true end},[1]={IsHuman=function()return human end},[2]={IsHuman=function()return false end}}
    C6FW=setmetatable({},{__index=function()return function()end end})
    CCBNative={Version=1,PluginSHA="d8cfa0d7696fa27cd372fd76e3c0a8a34cb02320685b58f8daaa85eaadacba82",LoaderSHA="828591a4fe4a2b5a9443fdc66bc8f163caf30395973d80f59f2674692afc438d"}
    GameConfiguration={IsNetworkMultiplayer=function() return """+mode+" end}")
    vm.execute(room)
    return vm
for fault in ('','CCBNative=nil','CCBNative.Version=2','CCBNative.PluginSHA="other"',
              'CCBNative.LoaderSHA="other"','C6FW=nil','C6FW.ActivatePlayer=false'):
    solo=seat('false')
    solo.execute(fault)
    assert solo.eval('ExposedMembers.CSFRoom.Status()')==('no_c6fw' if fault else 'ok')
    a,b=seat(),seat()
    b.execute(fault)
    def sync(lua):
        for vm in (a,b):vm.execute(lua)
    def check(expected):
        for vm in (a,b):assert vm.eval('ExposedMembers.CSFRoom.Status()')==expected
    def send(actor,vm,override=None):
        epoch,ready,_,proto,fw,loader=vm.eval('ExposedMembers.CSFRoom.Report')(actor)
        packet=dict(epoch=epoch,ready=ready,protocol=proto,framework=fw,loader=loader)
        packet.update(override or {})
        for target in (a,b):target.globals().vote(actor,target.table_from(packet))
    check('room_wait')
    sync('vote(0,{epoch=0,restart=1})')
    send(0,a);send(2,a);send(1,b,dict(epoch=0));check('room_wait')
    send(1,b);check('room_incompatible' if fault else 'ok')
    send(1,b,dict(protocol='old'));send(1,a);check('room_incompatible')
    sync('vote(1,{epoch=1,restart=1})')
    send(1,a);check('room_wait')
    send(0,a);check('ok')
    sync('human=false');check('room_wait')
    sync('human=true;vote(0,{epoch=2,restart=1})')
    send(1,a,dict(epoch=2));send(0,a);check('room_wait')
    send(1,a);check('ok')
    for vm in (a,b):vm.execute(room)
    check('room_wait')
assert seat('nil').eval('ExposedMembers.CSFRoom.Status()')=='room_incompatible'
print('PASS solo, two seats, missing, mismatch, sticky rejection, AI, replay, reconnect, reload, unknown mode')
# Exercise the actual UI retry loop against two independent Gameplay states.
view=(root/'UI/CSF_RoomView.lua').read_text(encoding='utf8')
for fault in (False,True):
    pair=[seat(),seat()]
    for i,vm in enumerate(pair):
        vm.globals().id=i
        vm.execute("""
        Events={MultiplayerPlayerConnected={Add=function(f) reset=f end}}
        ContextPtr={SetHide=function()end, SetUpdate=function(_,f) tick=f end}
        Game.GetLocalPlayer=function() return id end
        Players[id].IsTurnActive=function() return true end
        PlayerOperations={EXECUTE_SCRIPT=1}
        UI={RequestPlayerOperation=function(actor,op,p)
            assert(actor==id and op==1 and p.OnStart=="CSF_RoomReport")
            packet=p
        end}
        """)
        vm.execute(view)
    if fault:pair[1].execute("CCBNative.Version=0")
    for generation in range(2):
        if generation:
            for vm in pair:vm.execute("reset()")
        for n in range(6):
            messages=[]
            for i,vm in enumerate(pair):
                vm.execute("packet=nil;tick(1)")
                if vm.globals().packet is not None:messages.append((i,dict(vm.globals().packet)))
            if n==0:continue  # initial dispatch lost
            for i,msg in messages:
                for vm in pair:vm.globals().vote(i,vm.table_from(msg))
        assert not messages
        for vm in pair:
            assert vm.eval('ExposedMembers.CSFRoom.Status()')==('room_incompatible' if fault else 'ok')
print("PASS both real UI senders, lost delivery, reconnection, incompatible seat and idle suppression")
