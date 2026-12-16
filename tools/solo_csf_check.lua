local api=assert(ExposedMembers.CityStateFounder)
print("CSFQA-SOLO",side,context,api.GetRoomStatus(),api.GetAPIVersion())
if side=="B" then return not api.IsReady() and api.GetRoomStatus()=="no_c6fw" end
assert(api.IsReady())
if context=="GameCore_Tuner" then
    local civ
    for _,row in ipairs(api.GetCandidates()) do
        if row.CanReceiveInfluence and (not civ or row.Civ<civ) then civ=row.Civ end
    end
    local x,y=ExposedMembers.CSF.FindFoundLocation(0)
    assert(x and x>=0 and y>=0 and api.CheckLocation(0,x,y))
    local u=assert(UnitManager.InitUnit(0,"UNIT_CSF_ENVOY",x,y))
    local p=assert(api.BuildFoundRequest(0,u:GetID(),assert(civ),1))
    GameEvents.CSF_FoundRequest.Call(0,p)
    return true
end
local r=api.GetRequestStatus(0,1)
print("CSFQA-SOLO-result",r.State,r.Reason)
return r.State=="succeeded" and #api.GetFoundedCityStates()==1
