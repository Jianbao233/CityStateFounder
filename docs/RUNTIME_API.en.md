# City-State Founder Lua API v1

Use `ExposedMembers.CityStateFounder` in a running game with City-State Founder
v1.1.6 enabled. Gameplay and InGame UI can query this table, whose functions
read Gameplay state. Resolve the table when needed and check the API version
and native bridge before use.

## Runtime

- `GetAPIVersion() → integer`  
  Returns interface major version `1`, independently of the mod version.
- `IsReady() → boolean`  
  Reports whether the native founding bridge is available. Sites and free
  city-state slots are validated for individual requests.

- In 1.2.0 and later, network games require all seats to agree. Optional `GetRoomStatus()` returns
  `ok`, `room_wait` (awaiting reports), `room_incompatible` (missing or mismatched components),
  or `no_c6fw` (offline bridge unavailable). Recheck after loading or rejoining. Never spend a unit while waiting.

## City-states and plots

- `CheckLocation(ownerID:integer, x:integer, y:integer) → boolean, reason:string`  
  Checks the founder's native Settler placement and plot ownership. Coordinates
  are zero-based. The check consumes no unit and reserves no plot.
- `GetCandidates() → table[]`  
  Each row exposes `Civ`, `Name` (localization key), `Icon`, `Category`,
  `Bonus`, `BonusXP1`, `BonusXP2`, `Mode` and `CanReceiveInfluence`.
  Rows with `Mode = "unavailable"` may include `UnavailableReason`.
  `ReusePlayerID` is provisional and may change before submission.
- `GetFoundedCityStates() → table[]`  
  Returns founded city-states that still own the recorded city on its original
  tile. Rows contain `PlayerID`, `Civ` and `Leader`, with `ShortName`,
  `Description`, `Adjective` and `Color` where available. Copies have separate
  player IDs. This list excludes city-states that were present at game start.

## Founding requests

- `GetRequestSequence(ownerID:integer) → integer | nil, reason?`  
  Highest admitted request number for the player, initially 0.
- `BuildFoundRequest(ownerID:integer, unitID:integer, civType:string, requestID:integer) → table | nil, reason:string`  
  Builds a native operation payload from an existing City-State Envoy and
  its current coordinates. Build success means the payload is ready to submit
  in InGame UI with `UI.RequestPlayerOperation`. Use a new number above the
  admitted sequence and keep only one request in flight per player across
  all callers, including the built-in panel. The game supplies the
  authoritative actor to the Gameplay callback.
- `GetRequestStatus(ownerID:integer, requestID:integer) → table | nil, reason?`  
  Returns `State`, `RequestID` and `OwnerID`. States are
  `queued`, `running`, `succeeded`, `failed`, `superseded` and `unknown`.
  Completed requests also return `Reason`, `CityStateID` (-1 when absent),
  `X`, `Y` and `CityCreated`. When `failed` has `CityCreated = true`,
  a city exists and completion is unconfirmed. Do not found it again.
  Only the latest result is stored. Older details can be superseded.
  `unknown` means no outcome is available. Invalid IDs return
  `nil, "request_invalid"`.

InGame UI example, where `envoy` is the current player's City-State Envoy and
`civType` comes from the candidates list.

```lua
local csf = ExposedMembers.CityStateFounder
if not csf or csf.GetAPIVersion() ~= 1 or not csf.IsReady() then return end
local owner = Game.GetLocalPlayer()
local requestID = csf.GetRequestSequence(owner) + 1
local payload, reason = csf.BuildFoundRequest(owner, envoy:GetID(), civType, requestID)
if not payload then print(reason); return end
local accepted = UI.RequestPlayerOperation(owner, PlayerOperations.EXECUTE_SCRIPT, payload)
-- Retain payload and requestID and poll csf.GetRequestStatus(owner, requestID).
```

Poll status for the final outcome. After a timeout, retry with the saved payload
and original request number. Gameplay can query state or build the payload;
submit it using the game operation in InGame UI. `ExposedMembers` bridges Lua
contexts within one game process. Independent multiplayer is pending testing.
