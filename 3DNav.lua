local ADDON_NAME = ...
local C_Nav = C_Navigation
local C_Track = C_SuperTrack
local C_Map = C_Map
local Enum = Enum

-- API 지원 여부 확인
if not (C_Nav and C_Nav.GetFrame and C_Nav.GetDistance and C_Nav.WasClampedToScreen and C_Track) then
    return
end

-- 기본 설정값
local DEFAULTS = {
    enabled = true,
    scale = 1.0,
    alpha = 1.0,
    autoClearPin = true,
}

-- 추적 유형별 블리자드 기본 아이콘 텍스처 매핑
local ICON_ATLAS = {
    [Enum.SuperTrackingType.Quest] = "Navigation-Tracked-Icon",
    [Enum.SuperTrackingType.UserWaypoint] = "Waypoint-MapPin-Tracked",
    [Enum.SuperTrackingType.Content] = "Waypoint-MapPin-Tracked",
    [Enum.SuperTrackingType.Corpse] = "Navigation-Tombstone-Icon",
}

-- 메인 컨테이너 및 UI 요소 생성
local root = CreateFrame("Frame", "ThreeDNavFrame", UIParent)
root:SetSize(36, 36)
root:SetFrameStrata("HIGH")
root:EnableMouse(false)
root:Hide()

local holder = CreateFrame("Frame", nil, root)
holder:SetAllPoints(root)

local markerTex = holder:CreateTexture(nil, "ARTWORK")
markerTex:SetPoint("CENTER")

local pointerTex = holder:CreateTexture(nil, "OVERLAY")
pointerTex:SetAtlas("Navigation-Tracked-Arrow", true)
pointerTex:Hide()

local distLabel = holder:CreateFontString(nil, "OVERLAY", "GameFontNormal")
distLabel:SetPoint("TOP", markerTex, "BOTTOM", 0, -6)

-- 내부 상태 관리 테이블
local state = {
    navFrame = nil,
    currentAtlas = nil,
    isClamped = nil,
    cachedDist = -1,
    muteUntil = 0,
    pinTimer = nil,
}

-- 설정값 적용 함수
local function ApplySettings()
    holder:SetScale(ThreeDNavDB.scale or 1.0)
    holder:SetAlpha(ThreeDNavDB.alpha or 1.0)
end

-- 거리 텍스트 포맷팅
local function FormatRange(yards)
    if yards >= 1000 then
        return IN_GAME_NAVIGATION_RANGE:format(AbbreviateNumbers(yards))
    end
    return IN_GAME_NAVIGATION_RANGE:format(tostring(yards))
end

-- 매 프레임 좌표 및 방향 계산 (독자적인 타원형 스크린 경계 투영 로직)
local function OnFrameUpdate(self)
    local target = state.navFrame
    if not target or GetTime() < state.muteUntil then
        self:SetAlpha(0)
        return
    end

    local tx, ty = target:GetCenter()
    local ux, uy = UIParent:GetCenter()
    if not (tx and ty and ux and uy) then
        self:SetAlpha(0)
        return
    end

    local clamped = C_Nav.WasClampedToScreen()
    if clamped then
        local offsetX = tx - ux
        local offsetY = ty - uy
        local angle = math.atan2(offsetY, offsetX)

        -- 화면 비율에 맞춘 타원 반경 계산
        local radiusX = UIParent:GetWidth() * 0.38
        local radiusY = UIParent:GetHeight() * 0.36
        local posX = math.cos(angle) * radiusX
        local posY = math.sin(angle) * radiusY

        self:ClearAllPoints()
        self:SetPoint("CENTER", UIParent, "CENTER", posX, posY)

        -- 외곽 방향 화살표 회전 및 배치
        local iconRadius = (markerTex:GetWidth() * 0.5) + 6
        pointerTex:ClearAllPoints()
        pointerTex:SetPoint("CENTER", markerTex, "CENTER", math.cos(angle) * iconRadius, math.sin(angle) * iconRadius)
        pointerTex:SetRotation(angle - (math.pi * 0.5))

        if not state.isClamped then
            pointerTex:Show()
            distLabel:Hide()
            state.isClamped = true
        end
        self:SetAlpha(1)
    else
        if state.isClamped ~= false then
            self:ClearAllPoints()
            self:SetPoint("CENTER", target, "CENTER", 0, 0)
            pointerTex:Hide()
            state.isClamped = false
        end

        local rawDist = C_Nav.GetDistance()
        if type(rawDist) == "number" and not (issecretvalue and issecretvalue(rawDist)) then
            local rounded = math.floor(rawDist + 0.5)
            local trackType = C_Track.GetHighestPrioritySuperTrackingType()

            if trackType == Enum.SuperTrackingType.Quest and rounded <= 0 then
                self:SetAlpha(0)
                return
            end

            if rounded ~= state.cachedDist then
                distLabel:SetText(FormatRange(rounded))
                state.cachedDist = rounded
            end
            distLabel:Show()
        else
            distLabel:Hide()
        end

        -- 장애물 가림 상태에 따른 투명도 조절
        local occluded = (C_Nav.GetTargetState() == Enum.NavigationState.Occluded)
        self:SetAlpha(occluded and 0.55 or 1.0)
    end
end

-- 추적 대상 변경 시 유효성 검사 및 갱신
local function UpdateTrackingState()
    if not ThreeDNavDB or not ThreeDNavDB.enabled then
        root:Hide()
        return
    end

    local trackType = C_Track.GetHighestPrioritySuperTrackingType()
    local atlasName = ICON_ATLAS[trackType]

    if not (state.navFrame and atlasName) then
        root:Hide()
        return
    end

    -- 지도 핀 추적 중인데 실제 핀이 없는 경우 숨김
    if trackType == Enum.SuperTrackingType.UserWaypoint and C_Map and C_Map.HasUserWaypoint and not C_Map.HasUserWaypoint() then
        root:Hide()
        return
    end

    -- 퀘스트 영역 내부 진입 시 완료 상태가 아니면 숨김
    if trackType == Enum.SuperTrackingType.Quest and C_Minimap and C_Minimap.IsInsideQuestBlob then
        local qID = C_Track.GetSuperTrackedQuestID()
        if qID and qID > 0 and not (issecretvalue and issecretvalue(qID)) then
            if C_Minimap.IsInsideQuestBlob(qID) and not C_QuestLog.ReadyForTurnIn(qID) then
                root:Hide()
                return
            end
        end
    end

    if state.currentAtlas ~= atlasName then
        markerTex:SetAtlas(atlasName, true)
        state.currentAtlas = atlasName
        state.isClamped = nil
    end

    OnFrameUpdate(root)
    root:Show()
end

-- 이벤트 핸들러 등록
root:SetScript("OnUpdate", OnFrameUpdate)
root:RegisterEvent("ADDON_LOADED")
root:RegisterEvent("PLAYER_ENTERING_WORLD")
root:RegisterEvent("NAVIGATION_FRAME_CREATED")
root:RegisterEvent("NAVIGATION_FRAME_DESTROYED")
root:RegisterEvent("NAVIGATION_DESTINATION_REACHED")
root:RegisterEvent("SUPER_TRACKING_CHANGED")
root:RegisterEvent("USER_WAYPOINT_UPDATED")
root:RegisterEvent("QUEST_LOG_UPDATE")
root:RegisterEvent("QUEST_POI_UPDATE")
if C_Minimap and C_Minimap.IsInsideQuestBlob then
    root:RegisterEvent("PLAYER_INSIDE_QUEST_BLOB_STATE_CHANGED")
end

root:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        ThreeDNavDB = ThreeDNavDB or {}
        for k, v in pairs(DEFAULTS) do
            if ThreeDNavDB[k] == nil then
                ThreeDNavDB[k] = v
            end
        end
        ApplySettings()
        state.navFrame = C_Nav.GetFrame()
        UpdateTrackingState()

    elseif event == "PLAYER_ENTERING_WORLD" then
        state.navFrame = C_Nav.GetFrame()
        UpdateTrackingState()

    elseif event == "NAVIGATION_FRAME_CREATED" then
        state.navFrame = arg1 or C_Nav.GetFrame()
        UpdateTrackingState()

    elseif event == "NAVIGATION_FRAME_DESTROYED" then
        state.navFrame = nil
        root:Hide()

    elseif event == "SUPER_TRACKING_CHANGED" then
        state.navFrame = C_Nav.GetFrame()
        state.muteUntil = GetTime() + 0.15
        UpdateTrackingState()

    elseif event == "USER_WAYPOINT_UPDATED" then
        if C_Map and C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() then
            if state.pinTimer then state.pinTimer:Cancel() end
            state.pinTimer = C_Timer.NewTimer(0.05, function()
                if ThreeDNavDB.enabled and C_Map.HasUserWaypoint() and not C_Track.IsSuperTrackingUserWaypoint() then
                    C_Track.SetSuperTrackedUserWaypoint(true)
                end
            end)
        end
        UpdateTrackingState()

    elseif event == "NAVIGATION_DESTINATION_REACHED" then
        if ThreeDNavDB.enabled and ThreeDNavDB.autoClearPin then
            if C_Track.GetHighestPrioritySuperTrackingType() == Enum.SuperTrackingType.UserWaypoint then
                if C_Map and C_Map.ClearUserWaypoint then
                    C_Map.ClearUserWaypoint()
                    C_Track.SetSuperTrackedUserWaypoint(false)
                end
            end
        end
        UpdateTrackingState()

    else
        UpdateTrackingState()
    end
end)

-- 슬래시 명령어 (/3dnav 또는 /nav)
SLASH_THREEDNAV1 = "/3dnav"
SLASH_THREEDNAV2 = "/nav"
SlashCmdList["THREEDNAV"] = function(input)
    local cmd, val = strsplit(" ", input:trim():lower(), 2)

    if cmd == "on" then
        ThreeDNavDB.enabled = true
        UpdateTrackingState()
        print("|cff33ff99[3DNav]|r Enabled.")
    elseif cmd == "off" then
        ThreeDNavDB.enabled = false
        UpdateTrackingState()
        print("|cff33ff99[3DNav]|r Disabled.")
    elseif cmd == "toggle" then
        ThreeDNavDB.enabled = not ThreeDNavDB.enabled
        UpdateTrackingState()
        print("|cff33ff99[3DNav]|r Status: " .. (ThreeDNavDB.enabled and "ON" or "OFF"))
    elseif cmd == "scale" then
        local num = tonumber(val)
        if num and num >= 0.5 and num <= 2.5 then
            ThreeDNavDB.scale = num
            ApplySettings()
            print("|cff33ff99[3DNav]|r Scale set to " .. num)
        else
            print("|cff33ff99[3DNav]|r Usage: /3dnav scale <0.5 - 2.5> (Current: " .. ThreeDNavDB.scale .. ")")
        end
    elseif cmd == "alpha" then
        local num = tonumber(val)
        if num and num >= 0.1 and num <= 1.0 then
            ThreeDNavDB.alpha = num
            ApplySettings()
            print("|cff33ff99[3DNav]|r Opacity set to " .. num)
        else
            print("|cff33ff99[3DNav]|r Usage: /3dnav alpha <0.1 - 1.0> (Current: " .. ThreeDNavDB.alpha .. ")")
        end
    else
        print("|cff33ff99[3DNav]|r Commands:")
        print("  |cffffff00/3dnav on|r / |cffffff00off|r / |cffffff00toggle|r - Toggle 3D marker")
        print("  |cffffff00/3dnav scale 1.2|r - Set icon size (0.5 ~ 2.5)")
        print("  |cffffff00/3dnav alpha 0.8|r - Set opacity (0.1 ~ 1.0)")
    end
end
