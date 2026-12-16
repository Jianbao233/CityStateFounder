local step=0
return function(side,turn)
    local api=ExposedMembers.CityStateFounder
    if not api or not api.GetRoomStatus or not api.IsReady() or not ExposedMembers.CSFQA then return nil end
    local req,result=ExposedMembers.CSFQA()
    if result then print("CSFQA verified",result);return result end
    if side~=1 then return nil end
    if step==0 then
        step=1
        UI.RequestPlayerOperation(1,PlayerOperations.EXECUTE_SCRIPT,{OnStart="CSFQA"})
    elseif step==1 and req then
        step=2
        UI.RequestPlayerOperation(1,PlayerOperations.EXECUTE_SCRIPT,req)
    end
    return nil
end
