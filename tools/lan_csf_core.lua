local request
GameEvents.CSFQA.Add(function(actor,p)
    local api=ExposedMembers.CityStateFounder
    assert(actor==1 and api.IsReady() and not request)
    for id=0,1 do
        local player=Players[id]
        if not player:GetCities():GetCapitalCity() then
            for _,u in player:GetUnits():Members() do
                if u:GetType()==GameInfo.Units.UNIT_SETTLER.Index then
                    assert(player:GetCities():Create(u:GetX(),u:GetY()))
                    UnitManager.Kill(u,false)
                    break
                end
            end
        end
    end
    local civ
    for _,row in ipairs(api.GetCandidates()) do
        if row.CanReceiveInfluence and (not civ or row.Civ<civ) then civ=row.Civ end
    end
    local x,y=ExposedMembers.CSF.FindFoundLocation(actor)
    assert(x and y and x>=0 and y>=0 and api.CheckLocation(actor,x,y))
    local unit=assert(UnitManager.InitUnit(actor,"UNIT_CSF_ENVOY",x,y))
    request=assert(api.BuildFoundRequest(actor,unit:GetID(),assert(civ),1))
    print("CSFQA prepared",x,y,civ)
end)
ExposedMembers.CSFQA=function()
    if not request then return end
    local api=ExposedMembers.CityStateFounder
    local r=api.GetRequestStatus(1,1)
    if r.State=="failed" then error(r.Reason) end
    if r.State~="succeeded" then return request end
    local city=assert(Cities.GetCityInPlot(r.X,r.Y))
    assert(city:GetOwner()==r.CityStateID and not UnitManager.GetUnit(1,request.CSF_UnitID))
    local rows=api.GetFoundedCityStates()
    assert(#rows==1 and rows[1].Civ==request.CSF_Civ)
    return request,table.concat({"CSF120",r.X,r.Y,r.CityStateID,city:GetID(),rows[1].Civ},":")
end
