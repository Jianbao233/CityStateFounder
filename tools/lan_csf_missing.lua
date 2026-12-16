local api=ExposedMembers.CityStateFounder
if not api or not api.GetRoomStatus then return nil end
if api.IsReady() then return false end
if api.GetRoomStatus()~="room_incompatible" then return nil end
local p,why=api.BuildFoundRequest(side,0,"CIVILIZATION_AKKAD",1)
if p or why~="room_incompatible" or #api.GetFoundedCityStates()~=0 then return false end
return "CSF120-blocked"
