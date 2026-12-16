# 城邦缔造者 Lua API v1

适用于城邦缔造者 v1.1.6 及提供同版接口的后续版本。启用依赖 MOD 后，
在对局内通过 `ExposedMembers.CityStateFounder` 访问。可在 Gameplay 或 InGame UI
查询，由 Gameplay 返回当局状态。请在调用时取表，并检查 API 版本及原生桥是否就绪。

## 运行状态

- `GetAPIVersion() → integer`  
  返回接口主版本 `1`。这与 MOD 版本号分开。
- `IsReady() → boolean`  
  返回建邦所需的原生桥是否可用。地图地点和城邦槽位仍需逐笔校验。

- 从 v1.2.0 起，联机的 IsReady() 需要全房确认。新增可选方法 `GetRoomStatus()`。
  `ok` 可以提交，`room_wait` 等待席位回执，`room_incompatible` 组件缺失或不匹配，
  `no_c6fw` 单机缺少原生组件。读档、重连时重新确认，等待期间请勿消耗单位或重复发请求。

## 城邦与地点

- `CheckLocation(ownerID:integer, x:integer, y:integer) → boolean, reason:string`  
  按发起玩家的原版开拓者规则及归属检查地点，坐标从 0 开始。此查询不消耗单位，也不预留地块。
- `GetCandidates() → table[]`  
  查询候选。每项含 `Civ`（文明类型）、`Name`（本地化键）、`Icon`、`Category`、
  `Bonus`、`BonusXP1`、`BonusXP2`、`Mode`、`CanReceiveInfluence`。
  无法建立的条目 `Mode` 为 `unavailable`，可能附 `UnavailableReason`。
  `ReusePlayerID` 是当前候选槽位线索，提交时可能变化，调用者不应依赖它来分配玩家。
- `GetFoundedCityStates() → table[]`  
  查询本 MOD 建立且目前仍由对应城邦占有原建城地点的记录。每项含 `PlayerID`、
  `Civ`、`Leader`，可用时另有 `ShortName`、`Description`、`Adjective` 和 `Color`。
  副本有独立的 `PlayerID`。普通开局城邦不在此列表。

## 建邦请求

- `GetRequestSequence(ownerID:integer) → integer | nil, reason?`  
  查询该玩家 Gameplay 已接收的最大请求号，初始为 0。
- `BuildFoundRequest(ownerID:integer, unitID:integer, civType:string, requestID:integer) → table | nil, reason:string`  
  根据玩家、建邦使节 ID、城邦文明类型及新请求号生成原生操作参数。地点取使节当前坐标。
  返回成功只表示参数可提交，下一步由 InGame UI 调用 `UI.RequestPlayerOperation`。
  新请求号须大于已接收序号。每名玩家同一时刻只发一笔，包含本 MOD 自带面板。
  参数表是一次请求的快照，无需附玩家 ID，Gameplay 会从游戏回调识别真实发起者。
- `GetRequestStatus(ownerID:integer, requestID:integer) → table | nil, reason?`  
  按玩家和请求号查询状态，返回 `State`、`RequestID`、`OwnerID`。状态包括
  `queued`、`running`、`succeeded`、`failed`、`superseded`、`unknown`。
  成功或失败还会带 `Reason`、`CityStateID`（无城邦时 -1）、`X`、`Y`、`CityCreated`。
  若 `failed` 且 `CityCreated` 为 true，表示城市已建但收尾未完全确认，禁止重新建城。
  仅保存最新结果。更旧请求的详情可能已被覆盖；`unknown` 表示目前无法确认。
  无效 ID 返回 `nil, "request_invalid"`。

InGame UI 示例，`envoy` 是当前玩家选中的建邦使节，`civType` 来自候选表。

```lua
local csf = ExposedMembers.CityStateFounder
if not csf or csf.GetAPIVersion() ~= 1 or not csf.IsReady() then return end
local owner = Game.GetLocalPlayer()
local requestID = csf.GetRequestSequence(owner) + 1
local payload, reason = csf.BuildFoundRequest(owner, envoy:GetID(), civType, requestID)
if not payload then print(reason); return end
local accepted = UI.RequestPlayerOperation(owner, PlayerOperations.EXECUTE_SCRIPT, payload)
-- 保留 payload 和 requestID；稍后调用 csf.GetRequestStatus(owner, requestID)
```

用状态查询判断最终结果。超时后如需重试，请提交保存的原参数与原请求号。
Gameplay 可查询状态或构建参数，实际提交使用 InGame UI 的游戏操作入口。
`ExposedMembers` 是本机 Lua Context 桥，独立双机联机仍待验收。
