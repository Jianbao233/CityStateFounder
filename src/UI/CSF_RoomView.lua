-- Poll only on the local human's active turn. A new view never inherits a vote.
local initial, reset, elapsed, attempts = nil, true, 2, 0
local function poll(delta)
    elapsed = elapsed + delta
    if elapsed < (attempts < 6 and 1 or 10) then return end
    elapsed = 0
    local room = ExposedMembers and ExposedMembers.CSFRoom
    if not room or not room.Report then return end
    local id = Game.GetLocalPlayer()
    if not id or id < 0 or not Players[id] or not Players[id]:IsTurnActive() then return end
    local epoch, ready, receipt, protocol, framework, loader = room.Report(id)
    local p = {OnStart="CSF_RoomReport",epoch=epoch,protocol=protocol}
    if initial == nil then initial = epoch end
    if reset and epoch == initial then
        p.restart = 1
    else
        reset = false
        if receipt == ready or receipt == 0 then attempts = 0; return end
        p.ready, p.framework, p.loader = ready, framework, loader
    end
    attempts = attempts + 1
    pcall(UI.RequestPlayerOperation,id,PlayerOperations.EXECUTE_SCRIPT,p)
end
local function refresh()
    initial, reset, elapsed, attempts = nil, true, 2, 0
end
Events.MultiplayerPlayerConnected.Add(refresh)
if Events.MultiplayerPlayerDisconnected then Events.MultiplayerPlayerDisconnected.Add(refresh) end
ContextPtr:SetHide(false)
ContextPtr:SetUpdate(poll)
