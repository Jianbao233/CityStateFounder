-- ===========================================================================
-- CityStateFounder / 城邦缔造者 — 城邦选择面板（InGame 上下文）
-- 区段：InGameActions > AddUserInterfaces（Context=InGame）+ ImportFiles
--
-- 数据来源：ExposedMembers.CSF.GetDormantCityStates()
--   → 返回【本局休眠中的城邦】（= 预留槽位），每项含
--     PlayerID / Civ / Leader / Name / Icon / Category / Bonus / BonusXP1 / BonusXP2
--   为什么不列全池：预留城邦的身份在地图生成时就固定了，运行时改不了（T-65）
--
-- 架构约束：
--   - 原生 EXECUTE_SCRIPT 将建邦请求交给 Gameplay 入队，界面不直接修改世界。
--   - ExposedMembers 用于读取目录和结果；额外使者与能力由 Gameplay 验证。
-- ===========================================================================

include("InstanceManager");

-- ⭐ 旗标颜色兜底（2026-10-04）
--   本上下文（InGame）里 UI 表可用，所以在这里包装 UI.GetPlayerColors。
--   ⚠️ 千万不要用 ReplaceUIScript 去替换 CityBannerManager —— 那会连带旗标的
--      显示/隐藏逻辑一起替换掉，结果是"不崩但旗标不显示"（已踩两次）。
--   顺序：先 CopyRegistry（提供 CSF_GetCopySource），再 BannerColorFix。
include("CSF_CopyRegistry");
include("CSF_UICommon");

print("[CSF] CSF_Panel.lua loading (InGame context)");

-- ---------------------------------------------------------------------------
-- 状态
-- ---------------------------------------------------------------------------
local m_EntryIM        = nil;    -- 列表项 InstanceManager
local m_kDormant       = {};     -- 当前可选的城邦（混合方案：全部池 + 本局休眠标记）
local m_sSelectedCiv   = nil;    -- 选中的【文明】类型（不是玩家 ID）
-- ⚠️ 只保存【纯数字】，不保存单位对象：
--    Civ6 每个 UI context 有独立 Lua state，userdata 跨 context 会失效。
local m_iTargetX       = nil;    -- 使节所在 X
local m_iTargetY       = nil;    -- 使节所在 Y
local m_iTargetUnitID  = nil;    -- 使节的单位 ID（GameCore 侧用来精确删除它）
local m_iTargetOwnerID = nil;    -- 使节的拥有者玩家 ID
local g_CSFHint        = nil;    -- 面板的提示 Label（结果回传时更新它）
local REQUEST_TIMEOUT_SECONDS = 15;
local m_tRequests = {}; -- local requests survive closing the panel
local m_iClientRequestSeq = 0;

-- ---------------------------------------------------------------------------
-- ⭐ 接收 GameCore 的建邦结果（跨 VM 通信）
--    GameCore 侧在游戏事件里执行完建邦后，用 GameEvents.CSF_FoundResult 广播。
--
-- ⚠️⚠️ 必须做存在性守卫！
--    实测：某些 UI 上下文里 `GameEvents` 是 **nil**（探针在 InGame 状态读到
--    `type(GameEvents) == "nil"`）。若不加守卫，顶层直接索引会**让整个面板加载失败**。
--    另外 `.CSF_FoundResult` 这个事件在 GameCore 首次 Raise 之前可能还不存在，
--    所以 .Add 也要包在 pcall 里。
-- ---------------------------------------------------------------------------
local function CSF_RegisterResultListener()
    if GameEvents == nil then
        print("[CSF] WARN: GameEvents 在本上下文为 nil，结果回传不可用（不影响建邦本身）");
        return;
    end
    local ok = pcall(function()
        GameEvents.CSF_FoundResult.Add(function(bOk, sReason, iCsPlayer, iX, iY, iRequestID, iOwnerID)
            print("[CSF] GameEvents.CSF_FoundResult: ok=" .. tostring(bOk) ..
                  " reason=" .. tostring(sReason) .. " player=" .. tostring(iCsPlayer));
            CSF_OnFoundResult(bOk, sReason, iCsPlayer, iRequestID, iOwnerID);
        end);
    end);
    if ok then
        print("[CSF] 已注册 GameEvents.CSF_FoundResult 结果监听");
    else
        print("[CSF] WARN: GameEvents.CSF_FoundResult 注册失败（事件可能尚未创建）");
    end
end
CSF_RegisterResultListener();

-- ---------------------------------------------------------------------------
-- 工具
-- ---------------------------------------------------------------------------
local function CSF_Safe(f, ...)
    local ok, v = pcall(f, ...);
    if ok then return v end;
    return nil;
end

local function CSF_Loc(sKey)
    if sKey == nil then return "" end
    local s = CSF_Safe(function() return Locale.Lookup(sKey) end);
    return s or sKey;
end

local function CSF_TrackRequest()
    local owner = m_iTargetOwnerID;
    if owner == nil or Game.GetLocalPlayer() ~= owner then return nil; end
    local request = m_tRequests[owner];
    if request then return request; end
    local api = ExposedMembers and ExposedMembers.CSF;
    local pending = api and api.GetPendingRequest and CSF_Safe(api.GetPendingRequest, owner);
    if pending then
        request = {
            deadline = UI.GetElapsedTime() + REQUEST_TIMEOUT_SECONDS,
            params = {OnStart="CSF_FoundRequest", CSF_RequestID=pending.RequestID,
                CSF_Civ=pending.Civ, CSF_X=pending.X, CSF_Y=pending.Y, CSF_UnitID=pending.UnitID},
        };
        m_tRequests[owner] = request;
    end
    return request;
end

local function CSF_ShowRequest(request)
    request.timedOut = UI.GetElapsedTime() >= request.deadline;
    Controls.CSFConfirmButton:SetDisabled(not request.timedOut);
    Controls.CSFConfirmButton:SetText(CSF_Loc(request.timedOut and "LOC_CSF_PANEL_RETRY_REQUEST" or "LOC_CSF_PANEL_CONFIRM"));
    Controls.CSFHint:SetText(CSF_Loc(request.timedOut and "LOC_CSF_PANEL_REQUEST_TIMEOUT" or "LOC_CSF_PANEL_PENDING"));
end

-- 按规则集选宗主加成文本（照抄 FrontEnd/CityStatePicker.lua:94-111 的逻辑）
local function CSF_PickBonusText(kEntry)
    local bXP2 = CSF_Safe(function() return IsExpansion2Enabled() end);
    local bXP1 = CSF_Safe(function() return IsExpansion1Enabled() end);

    if kEntry.BonusXP2 ~= nil and bXP2 == true then
        return CSF_Loc(kEntry.BonusXP2);
    elseif kEntry.BonusXP1 ~= nil and bXP1 == true then
        return CSF_Loc(kEntry.BonusXP1);
    end
    return CSF_Loc(kEntry.Bonus);
end

local function CSF_CategoryLoc(sCat)
    -- 类别显示：官方键是 LOC_CITY_STATES_TYPE_<类别>（不是 LOC_CITY_STATE_CATEGORY_*）
    --   实测 CityStates.CityStateCategory 的取值为
    --   TRADE / INDUSTRIAL / MILITARISTIC / SCIENTIFIC / RELIGIOUS / CULTURAL
    if sCat == nil then return "" end
    local sKey = "LOC_CITY_STATES_TYPE_" .. tostring(sCat);
    local s = CSF_Safe(function() return Locale.Lookup(sKey) end);
    if s == nil or s == "" or s == sKey then
        return "";                 -- 查不到就不显示，别把原始键名摆出来
    end
    return s;
end

-- ---------------------------------------------------------------------------
-- 面板开关
-- ---------------------------------------------------------------------------
function CSF_IsOpen()
    return not Controls.CSFRoot:IsHidden();
end

function CSF_Close()
    Controls.CSFRoot:SetHide(true);
    -- 官方关闭方式（与 QueuePopup 配对）
    CSF_Safe(function() UIManager:DequeuePopup(ContextPtr) end);
    m_sSelectedCiv   = nil;
    m_iTargetX       = nil;
    m_iTargetY       = nil;
    m_iTargetUnitID  = nil;
    m_iTargetOwnerID = nil;
    Controls.CSFConfirmButton:SetDisabled(false);
    Controls.CSFConfirmButton:SetText(CSF_Loc("LOC_CSF_PANEL_CONFIRM"));
end

-- ---------------------------------------------------------------------------
-- 出场动画：**已刻意移除**
--   官方弹窗（Base/Assets/UI/Popups/PopupDialog.lua:344-349）会显式调
--     SetToBeginning() + Play()
--   但实测本面板在脚本打开时动画**不会推进**，会停在 Begin 位移上：
--     · SlideAnim 停在 Begin="0,-24" → 面板永久偏上 24px（用户反馈"太靠近屏幕边缘"）
--     · AlphaAnim 停在 AlphaBegin="0" → 整个面板透明（更不可接受）
--   → 结论：**不做出场动画，换取精确居中**。`lint.js` 的 no-anim WARN 是有意保留的。
-- ---------------------------------------------------------------------------

function CSF_Open()
    -- ⚠️ 用 UIManager:QueuePopup 显示（官方 popup 面板的标准做法，
    --    见 DiplomacyActionView / ReligionScreen / Options 等）。
    --    只靠 SetHide(false) 在某些情况下面板不会真正显示到前台。
    CSF_Safe(function() UIManager:QueuePopup(ContextPtr, PopupPriority.Current) end);
    Controls.CSFRoot:SetHide(false);
    g_CSFHint  = Controls.CSFHint;    -- 记住提示 Label，供结果回传时更新
    Controls.CSFConfirmButton:SetDisabled(false);
    Controls.CSFConfirmButton:SetText(CSF_Loc("LOC_CSF_PANEL_CONFIRM"));
    CSF_Refresh();
    local request = CSF_TrackRequest();
    if request then CSF_ShowRequest(request); end
end

-- ---------------------------------------------------------------------------
-- 列表刷新
-- ---------------------------------------------------------------------------
function CSF_Refresh()
    m_EntryIM:ResetInstances();
    m_kDormant = {};
    m_sSelectedCiv = nil;
    Controls.CSFSelectedName:SetText("");
    Controls.CSFSelectedBonus:SetText("");

    -- 取【全部可建立城邦】（混合方案：优先复用本局休眠玩家，兜底动态创建）
    local fGet = nil;
    if ExposedMembers ~= nil and ExposedMembers.CSF ~= nil then
        fGet = ExposedMembers.CSF.GetFoundableCityStates;
    end
    if fGet == nil then
        print("[CSF] ExposedMembers.CSF.GetFoundableCityStates 不可用");
        Controls.CSFHint:SetText(CSF_Loc("LOC_CSF_PANEL_NO_POOL"));
        return;
    end

    local tAll = CSF_Safe(fGet) or {};

    -- ⭐ 只列【真正能建】的城邦（Mode == "reuse"）。
    --   为什么要过滤：本局只有 N 个城邦（N 由开局设置决定），
    --   其余 48-N 个在运行时建不出「完全可用」的城邦（引擎不支持，见 T-115/T-118）。
    --   列出来却点不了只会让人困惑，所以直接只显示可用的，并提示如何获得更多。
    -- ⭐ 只列【真正能建】的城邦。
    --
    --   2026-10-06 更新：现在有**两条**可用路径，都要列：
    --     · "reuse" —— 本局已有同文明休眠玩家 → 直接复用
    --     · "slot"  —— 该文明有自己的未激活预注册槽 → 激活它。
    --     · "register" —— 按本次请求在空槽登记身份；不增加开局城邦数。
    --     · "copy"   —— 原版已在场时，使用另一个干净预注册槽复制同文明身份；
    --                  建城前后都要按目标格城市归属复查，不能以放移民代替成功。
    --
    --   仍然不列 "retarget" / "dynamic" / "unavailable"：
    --   前者改文明（实测挂起），后者是半成品 —— 列出来却点不了只会让人困惑。
    local tList = {};
    for _, kEntry in ipairs(tAll) do
        if kEntry.Mode == "reuse" or kEntry.Mode == "slot" or kEntry.Mode == "register" or kEntry.Mode == "copy" then
            tList[#tList + 1] = kEntry;
        end
    end
    m_kDormant = tList;

    if #tList == 0 then
        -- 只有【所有候选项都明确报告 no_free_slot】才说容量耗尽；
        -- native_unavailable / nil 等缺桥或未知原因不能冒充容量耗尽。
        local bAllNoSlot = #tAll > 0;
        for _, kEntry in ipairs(tAll) do
            if kEntry.UnavailableReason ~= "no_free_slot" then
                bAllNoSlot = false;
                break;
            end
        end
        if bAllNoSlot then
            Controls.CSFHint:SetText(CSF_Loc("LOC_CSF_REASON_NO_SLOT"));
        else
            Controls.CSFHint:SetText(CSF_Loc("LOC_CSF_PANEL_NO_POOL"));
        end
        return;
    end
    -- ⭐ 先检查【当前位置能不能建】，让玩家点之前就知道（避免白点一次）
    local fValid = (ExposedMembers ~= nil and ExposedMembers.CSF ~= nil)
                   and ExposedMembers.CSF.IsValidLocation or nil;
    local sSpotMsg = "";
    if fValid ~= nil and m_iTargetX ~= nil and m_iTargetY ~= nil then
        local ok, bOk, sWhy = pcall(fValid, m_iTargetX, m_iTargetY, m_iTargetOwnerID);
        if ok and bOk ~= true then
            sSpotMsg = "  ⚠️ " .. CSF_ReasonText(sWhy);
            print("[CSF] panel: 当前位置不可建邦 -> " .. tostring(sWhy));
        end
    end

    -- 提示里带上"可选种类 / 场上实际城邦数"，让玩家知道还能不能更多
    --   ⭐ 第一个数是【候选种类数】，不是槽位数；同一种可以重复建立。
    --   ⚠️ 场上数量必须用 active（真实有城），不能用 total（含隔离无城），
    --      也不能用池大小（48 是数据池，不是本局城邦数）。
    local iGameActive = nil;
    local fStats = (ExposedMembers ~= nil and ExposedMembers.CSF ~= nil)
                   and ExposedMembers.CSF.GetGameCityStateStats or nil;
    if fStats ~= nil then
        local okS, kStats = pcall(fStats);
        if okS and type(kStats) == "table" and type(kStats.active) == "number" and kStats.active >= 0 then
            iGameActive = kStats.active;
            print("[CSF] panel: 本局城邦统计 active=" .. tostring(kStats.active) ..
                  " total=" .. tostring(kStats.total) ..
                  " dormant=" .. tostring(kStats.dormant) ..
                  " pending=" .. tostring(kStats.pending) ..
                  " pool=" .. tostring(kStats.pool));
        end
    end
    local sActiveText = (iGameActive ~= nil) and tostring(iGameActive)
                        or CSF_Loc("LOC_CSF_PANEL_COUNT_UNKNOWN");

    Controls.CSFHint:SetText(
        CSF_Loc("LOC_CSF_PANEL_HINT") .. "[NEWLINE]" ..
        CSF_Loc("LOC_CSF_PANEL_COUNT_PRE") .. " " .. tostring(#tList) .. " " ..
        CSF_Loc("LOC_CSF_PANEL_COUNT_MID") .. " " .. sActiveText .. " " ..
        CSF_Loc("LOC_CSF_PANEL_COUNT_SUF") ..
        (sSpotMsg ~= "" and ("[NEWLINE]" .. sSpotMsg) or ""));
    print("[CSF] panel: 本局可选城邦种类 " .. tostring(#tList) ..
          " 个（本局场上城邦 active " .. tostring(iGameActive) .. " 个）");

    local iReusable = 0;
    for _, kEntry in ipairs(tList) do
        local kInst = m_EntryIM:GetInstance();

        kInst.CSFEntryIcon:SetIcon(kEntry.Icon or "ICON_CIVILIZATION_AMSTERDAM");
        kInst.CSFEntryName:SetText(CSF_Loc(kEntry.Name));
        kInst.CSFEntryCategory:SetText(CSF_CategoryLoc(kEntry.Category));

        -- reuse / slot / copy 都要求完整机制，显示统一不加技术角标
        iReusable = iReusable + 1;
        kInst.CSFEntryStatus:SetText("");

        -- 加成摘要（截断显示，完整文本在下方详情区）
        kInst.CSFEntryBonus:SetText(CSF_PickBonusText(kEntry));

        local sCiv = kEntry.Civ;
        kInst.CSFEntryButton:RegisterCallback(Mouse.eLClick, function()
            CSF_SelectEntry(sCiv);
        end);
    end

    print("[CSF] panel: " .. tostring(#tList) .. " 个可选城邦；" ..
          tostring(iReusable) .. " 个通过可用路径筛选，实际结果待建邦验收");

    Controls.CSFCityStateStack:CalculateSize();
    Controls.CSFCityStateScroll:CalculateSize();
end

function CSF_SelectEntry(sCiv)
    if m_iTargetOwnerID and m_tRequests[m_iTargetOwnerID] then return; end
    m_sSelectedCiv = sCiv;
    for _, kEntry in ipairs(m_kDormant) do
        if kEntry.Civ == sCiv then
            Controls.CSFSelectedName:SetText(CSF_Loc(kEntry.Name));
            local sBonus = CSF_PickBonusText(kEntry);
            if not kEntry.CanReceiveInfluence then
                sBonus = sBonus .. "[NEWLINE][COLOR:255,180,120,255]" ..
                         CSF_Loc("LOC_CSF_PANEL_DYNAMIC_WARN") .. "[ENDCOLOR]";
            end
            Controls.CSFSelectedBonus:SetText(sBonus);
            break;
        end
    end
end

-- ---------------------------------------------------------------------------
-- 缔造者优势：给建立者 1 个使者
--   依据 Base/Assets/UI/PartialScreens/CityStates.lua:755-760
-- ---------------------------------------------------------------------------
-- 接触和奖励由 Gameplay 完成并读回；UI 不再支出现有使者。

-- ---------------------------------------------------------------------------
-- 确认建立
--
-- ⚠️ 为什么要"下单"而不是"直接建"（实测教训 T-94）：
--    `AddPlayer` / `SetPlayerLeader` / `Cities:Create` 是改变引擎结构的重操作。
--    如果直接在 **UI 按钮回调的调用栈内**执行，引擎此刻正在遍历相关数据，
--    结构被改动 → **崩溃弹窗**（实测：日志停在 `dynamic: created player 54` 之后就断了）。
--    对照实验：同样的函数在 tuner 上下文、在 `InGame` UI 状态里单独调用都正常。
--    → 所以 UI 只把请求交给 GameCore 排队，由 GameCore 在游戏事件里执行。
-- ---------------------------------------------------------------------------
function CSF_OnConfirm()
    local room = ExposedMembers and ExposedMembers.CSFRoom
    if room and room.Status() ~= "ok" then
        Controls.CSFHint:SetText(CSF_ReasonText(room.Status()))
        return
    end
    local owner = m_iTargetOwnerID;
    if owner == nil or owner ~= Game.GetLocalPlayer() or UI.RequestPlayerOperation == nil or
       PlayerOperations == nil or PlayerOperations.EXECUTE_SCRIPT == nil then return; end
    local request = CSF_TrackRequest();
    local retry = request ~= nil;
    local now = UI.GetElapsedTime();
    if retry then
        if now < request.deadline then return; end
    else
        local x, y = m_iTargetX, m_iTargetY;
        if m_sSelectedCiv == nil or x == nil or y == nil or x < 0 or y < 0 then return; end
        local previous = Game:GetProperty("CSF_SyncSequence_" .. tostring(owner)) or 0;
        m_iClientRequestSeq = math.max(m_iClientRequestSeq,previous) + 1;
        request = {params={OnStart="CSF_FoundRequest", CSF_Civ=m_sSelectedCiv, CSF_X=x, CSF_Y=y,
            CSF_UnitID=m_iTargetUnitID, CSF_RequestID=m_iClientRequestSeq}};
        m_tRequests[owner] = request;
    end
    request.deadline = now + REQUEST_TIMEOUT_SECONDS;
    CSF_ShowRequest(request);
    if retry then
        print("[CSF] retrying founding request owner=" .. owner .. " request=" .. request.params.CSF_RequestID);
    end
    local ok, accepted = pcall(UI.RequestPlayerOperation,owner,PlayerOperations.EXECUTE_SCRIPT,request.params);
    -- A dispatch exception or a rejected retry leaves the original outcome unknown.
    if ok and accepted == false and not retry and m_tRequests[owner] == request then
        m_tRequests[owner] = nil;
        Controls.CSFConfirmButton:SetDisabled(false);
        Controls.CSFHint:SetText(CSF_Loc("LOC_CSF_PANEL_INVALID_LOCATION"));
    end
end

-- 接收 GameCore 的执行结果（跨 VM：GameCore 用 GameEvents 广播）
--
-- ⚠️ 结果有【两条通道】：GameEvents 广播 + UI 轮询兜底（因为某些上下文里 GameEvents 为 nil）。
--    两条都可能触发 → 必须去重，否则 `CSF_GiveFounderEnvoy` 会**重复给使者**。
function CSF_OnFoundResult(bOk, sReason, iCsPlayer, iRequestID, iOwnerID)
    local request = m_tRequests[iOwnerID];
    if not request or request.params.CSF_RequestID ~= iRequestID then return; end
    if iOwnerID ~= m_iTargetOwnerID or iOwnerID ~= Game.GetLocalPlayer() or not CSF_IsOpen() then return; end
    m_tRequests[iOwnerID] = nil;
    Controls.CSFConfirmButton:SetDisabled(false);
    Controls.CSFConfirmButton:SetText(CSF_Loc("LOC_CSF_PANEL_CONFIRM"));
    print("[CSF] 建邦结果: ok=" .. tostring(bOk) .. " reason=" .. tostring(sReason) ..
          " player=" .. tostring(iCsPlayer));
    if bOk == true then
        if CSF_SynchronizeFoundedIdentities ~= nil and not CSF_SynchronizeFoundedIdentities() then
            if g_CSFHint then g_CSFHint:SetText(CSF_ReasonText("founding_ui_identity_unconfirmed")); end
            return;
        end
        print("[CSF] 城邦已建立，player=" .. tostring(iCsPlayer));
        CSF_Close();
    else
        -- 把机器错误码翻译成玩家能看懂的话
        if g_CSFHint ~= nil then
            local text = CSF_ReasonText(sReason);
            if sReason ~= "request_interrupted_unconfirmed" then
                text = CSF_Loc("LOC_CSF_PANEL_FOUND_FAIL") .. " " .. text;
            end
            g_CSFHint:SetText(text);
        end
    end
end

-- 错误码 → 玩家可读文本
function CSF_ReasonText(sReason)
    if sReason == "room_wait" then return CSF_Loc("LOC_CSF_ROOM_WAIT") end
    if sReason == "room_incompatible" or sReason == "no_c6fw" then return CSF_Loc("LOC_CSF_ROOM_OFF") end
    if sReason == "copy_city_name_unavailable" then
        return "该城邦缺少可用的城市名称，尚未创建副本。";
    end
    if sReason == "copy_city_name_unconfirmed" then
        return "副本城市已创建，但真实名称未确认。请勿重复建城；需检查已有副本。";
    end
    if sReason == "founding_legacy_record_unconfirmed" then
        -- 旧记录缺 StockBefore：不能在发奖前证明库存基线，已停止发奖。
        -- 绝不能套用下面“城市已创建”的通用文案。
        return CSF_Loc("LOC_CSF_REASON_LEGACY_RECORD");
    end
    if type(sReason) == "string" and sReason:sub(1, 9) == "founding_" then
        return "城邦城市已创建，但身份、AI、城防、接触或使者初始化未确认。请勿重复建城；需检查建邦记录。";
    end
    local kMap = {
        bad_args          = "LOC_CSF_REASON_BAD_ARGS",
        no_plot           = "LOC_CSF_REASON_NO_PLOT",
        native_invalid_location = "LOC_CSF_REASON_ENGINE_LOCATION",
        location_check_unavailable = "LOC_CSF_REASON_LOCATION_UNAVAILABLE",
        owned_restore_failed = "LOC_CSF_REASON_OWNER_RESTORE_FAILED",
        water             = "LOC_CSF_REASON_WATER",
        owned_own         = "LOC_CSF_REASON_OWNED_OWN",
        owned_by_other    = "LOC_CSF_REASON_OWNED_OTHER",
        owned_not_cleared = "LOC_CSF_REASON_OWNED_NOT_CLEARED",
        too_close         = "LOC_CSF_REASON_TOO_CLOSE",
        map_edge          = "LOC_CSF_REASON_MAP_EDGE",
        too_little_land   = "LOC_CSF_REASON_LITTLE_LAND",
        no_free_slot      = "LOC_CSF_REASON_NO_SLOT",
        no_leader         = "LOC_CSF_REASON_NO_LEADER",
        no_worldbuilder   = "LOC_CSF_REASON_NO_WB",
        silent_fail       = "LOC_CSF_REASON_SILENT",
        create_threw      = "LOC_CSF_REASON_CREATE_THREW",
        copy_create_threw = "LOC_CSF_REASON_CREATE_THREW",
        copy_create_silent_fail = "LOC_CSF_REASON_SILENT",
        snapshot_inconsistent = "LOC_CSF_REASON_SILENT",
        color_copy_failed = "LOC_CSF_REASON_SILENT",
        dynamic_disabled  = "LOC_CSF_REASON_DISABLED",
        threw             = "LOC_CSF_REASON_THREW",
        request_interrupted_unconfirmed = "LOC_CSF_REASON_REQUEST_INTERRUPTED",
    };
    local sKey = kMap[tostring(sReason)];
    if sKey == nil then
        return tostring(sReason);       -- 未知原因就原样显示
    end
    local sText = CSF_Loc(sKey);
    if sText == sKey then
        return tostring(sReason);       -- 没查到本地化就退回错误码
    end
    return sText;
end

-- ---------------------------------------------------------------------------
-- 入口：由 UnitPanel 补丁通过 LuaEvents 调用
--   参数全是【纯数字】：坐标 + 单位 ID + 拥有者 ID
--   （跨 context 不能传 userdata 单位对象，否则对方拿到 nil）
-- ---------------------------------------------------------------------------
function CSF_OpenAt(iX, iY, iUnitID, iOwnerID)
    m_iTargetX       = iX;
    m_iTargetY       = iY;
    m_iTargetUnitID  = iUnitID;
    m_iTargetOwnerID = iOwnerID;
    CSF_Open();
end

LuaEvents.CSF_OpenPanel.Add(function(iX, iY, iUnitID, iOwnerID)
    print("[CSF] CSF_OpenPanel received: pos=(" .. tostring(iX) .. "," .. tostring(iY) ..
          ") unitID=" .. tostring(iUnitID) .. " owner=" .. tostring(iOwnerID));
    CSF_OpenAt(iX, iY, iUnitID, iOwnerID);
end);

-- ---------------------------------------------------------------------------
-- 初始化
-- ---------------------------------------------------------------------------
function CSF_Initialize()
    m_EntryIM = InstanceManager:new("CSFCityStateSlot", "CSFEntryButton", Controls.CSFCityStateStack);

    Controls.CSFCloseButton:RegisterCallback(Mouse.eLClick, function() CSF_Close() end);
    Controls.CSFCancelButton:RegisterCallback(Mouse.eLClick, function() CSF_Close() end);
    Controls.CSFConfirmButton:RegisterCallback(Mouse.eLClick, function() CSF_OnConfirm() end);

    Controls.CSFRoot:SetHide(true);

    -- ⭐ 结果轮询兜底：某些 UI 上下文里 GameEvents 为 nil（实测），
    --    这时靠这里定时向 GameCore 拉"最后一次执行结果"。
    --    （用序号判断是不是新结果，避免重复处理。）
    CSF_Safe(function()
        ContextPtr:SetUpdate(function()
            if not CSF_IsOpen() then return; end
            local request = CSF_TrackRequest();
            if not request then return; end
            local api = ExposedMembers and ExposedMembers.CSF;
            if api and api.GetLastResult then
                local ok, seq, success, reason, player, x, y, requestID, owner =
                    pcall(api.GetLastResult,m_iTargetOwnerID);
                if ok and requestID == request.params.CSF_RequestID and owner == m_iTargetOwnerID then
                    CSF_OnFoundResult(success, reason, player, requestID, owner);
                    return;
                end
            end
            local timedOut = UI.GetElapsedTime() >= request.deadline;
            if timedOut ~= request.timedOut then
                CSF_ShowRequest(request);
                if timedOut then print("[CSF] founding request timed out owner=" .. m_iTargetOwnerID ..
                    " request=" .. request.params.CSF_RequestID); end
            end
        end);
    end);

    -- ESC 关闭  +  Ctrl+E 打开
    --
    -- ⭐⭐ 2026-10-05 新增热键（Ctrl+E）。
    --
    --   为什么加：本 mod 原来**唯一**的面板入口是「建邦使节」单位上的动作，
    --   而那个动作**必须替换 UnitPanel 上下文**才能注入（官方钩子
    --   LateCheckActionBeforeAdd 只能改既有动作，不能凭空新增）。
    --
    --   问题：`CCB经典版` **也替换了 UnitPanel**（LoadOrder 19999，我们 500000）
    --   → ReplaceUIScript 是独占的 → **我们覆盖了它，它的 UnitPanel 功能失效**。
    --
    --   而热键走的是**本面板自己的输入处理器**（InGame 上下文），
    --   **完全不碰 UnitPanel** → **与经典版零冲突**。
    --
    --   注意：热键只是**多一个入口**，使节单位与它的动作都保留不变。
    --   ⚠️⚠️⚠️ 2026-10-06 修正：**输入结构体是【对象】，必须用方法取值！**
    --
    --   原来写的是 `kInputStruct.keyCode` / `kInputStruct.controlDown`
    --   —— 这两个**字段都不存在**（永远是 nil）→ 热键**从来没触发过**，
    --   而且**原来的 ESC 关闭也是同样写法 → 也一直是坏的**。
    --
    --   正确 API（游戏自己的源码为证）：
    --     pInputStruct:GetKey()            ActionPanel.lua:1097 / WorldBuilder.lua:32
    --     pInputStruct:IsControlDown()     WorldBuilder.lua:32
    --     pInputStruct:IsShiftDown()       ActionPanel.lua:1097
    --     pInputStruct:IsAltDown()         CreditsScreen.lua:60
    --   例：WorldBuilder.lua:32
    --     elseif uiKey == Keys.Z and pInputStruct:IsControlDown() then
    ContextPtr:SetInputHandler(function(pInputStruct)
        local uiKey = pInputStruct:GetKey();
        if uiKey == Keys.VK_ESCAPE and not Controls.CSFRoot:IsHidden() then
            CSF_Close();
            return true;
        end
        -- Ctrl+E：打开/关闭面板
        if uiKey == Keys.VK_E and pInputStruct:IsControlDown() then
            if Controls.CSFRoot:IsHidden() then
                print("[CSF] 热键 Ctrl+E：打开面板");
                CSF_Open();
            else
                print("[CSF] 热键 Ctrl+E：关闭面板");
                CSF_Close();
            end
            return true;
        end
        -- ⭐⭐⭐ 实验热键 Ctrl+Shift+R（临时，2026-10-11）：
        --   验证 UI.RefreshColorSet() + UI.RebuildColorDB() 能否为
        --   "游戏中途激活的城邦槽"生成 UI 颜色表项。测完删除本段与下面的函数。
        if uiKey == Keys.VK_R and pInputStruct:IsControlDown() and pInputStruct:IsShiftDown() then
            if type(CSF_EXP_ColorRefreshTest) == "function" then
                CSF_EXP_ColorRefreshTest();
            else
                print("[CSF_EXP] CSF_EXP_ColorRefreshTest 未定义 —— 实验代码没加载？");
            end
            return true;
        end
        return false;
    end, true);

    print("[CSF] CSF_Panel initialized（面板入口：建邦使节动作 / 热键 Ctrl+E）");
end

-- ===========================================================================
-- ⭐⭐⭐ 实验（临时，2026-10-11）：UI 颜色表刷新测试
--   问题：UI.GetPlayerColors(playerID) 对"游戏中途激活的城邦槽"返回 nil。
--         该表在【开局 / 读档时构建一次并缓存】，之后不再刷新。
--   假设：官方 API UI.RefreshColorSet() + UI.RebuildColorDB() 能重建它。
--   依据（Firaxis 自己写的注释，逐字）：
--     DLC/BarbarianClansMode/UI/Replacements/CityBannerManager_BarbarianClansMode.lua:239-253
--       -- Colors are normally assigned during game loading/startup and cached.
--       -- Adding a new city during gameplay requires invalidating and rebuilding that cache.
--       -- This was also a problem with WorldBuilder Advanced Mode so these exposures already existed.
--       UI.RefreshColorSet();
--       UI.RebuildColorDB();
--   用法：游戏里按 Ctrl+Shift+R，看 Lua.log 里 grep [CSF_EXP]。
--   测完：删除本段函数与输入处理器里的那段热键。
-- ===========================================================================
local function CSF_EXP_ColorSnapshot()
    local t = {};
    for i = 0, 63 do
        local ok, p, s = pcall(UI.GetPlayerColors, i);
        if ok and p ~= nil then
            t[#t + 1] = i .. "=(" .. tostring(p) .. "," .. tostring(s) .. ")";
        end
    end
    if #t == 0 then return "<0..63 全部 nil>"; end
    return table.concat(t, " ");
end

function CSF_EXP_ColorRefreshTest()
    print("[CSF_EXP] ===== 颜色表刷新测试 开始 =====");
    print("[CSF_EXP] BEFORE 有颜色的槽: " .. CSF_EXP_ColorSnapshot());

    local ok1, e1 = pcall(UI.RefreshColorSet);
    print("[CSF_EXP] UI.RefreshColorSet()  ok=" .. tostring(ok1) .. " err=" .. tostring(e1));

    local ok2, e2 = pcall(UI.RebuildColorDB);
    print("[CSF_EXP] UI.RebuildColorDB()   ok=" .. tostring(ok2) .. " err=" .. tostring(e2));

    print("[CSF_EXP] AFTER  有颜色的槽: " .. CSF_EXP_ColorSnapshot());

    for i = 0, 63 do
        local ok, p, s = pcall(UI.GetPlayerColors, i);
        if ok and p ~= nil then
            print(string.format("[CSF_EXP] slot %d primary=%s secondary=%s", i, tostring(p), tostring(s)));
        end
    end
    print("[CSF_EXP] ===== 颜色表刷新测试 结束 =====");
end

ContextPtr:SetInitHandler(CSF_Initialize);
ContextPtr:SetShutdown(function()
    print("[CSF] CSF_Panel shutdown");
end);
