local BRPlayerCharacterBase = {
  ServerRPC = {},
  ClientRPC = {},
  MulticastRPC = {},
  LuaEventContainer = {}
}

BRPlayerCharacterBase.ServerRPC.ServerRPC_NearDeathGiveupRescue = {
  Reliable = true,
  Params = {}
}

BRPlayerCharacterBase.ServerRPC.ServerRPC_CarryDeadBox = {
  Reliable = true,
  Params = {
    UEnums.EPropertyClass.Object
  }
}

BRPlayerCharacterBase.ServerRPC.RPC_Server_GmPlayAction = {
  Reliable = true,
  Params = {
    UEnums.EPropertyClass.Int
  }
}

BRPlayerCharacterBase.MulticastRPC.MulticastRPC_GmPlayAction = {
  Reliable = true,
  Params = {
    UEnums.EPropertyClass.Int
  }
}

BRPlayerCharacterBase.ClientRPC.RPC_Client_SetShouldCheckPassWall = {
  Reliable = true,
  Params = {
    UEnums.EPropertyClass.Bool
  }
}

local ENetRole = import("ENetRole")
local EPawnState = import("EPawnState")
local ESpecialMovementType = import("ESpecialMovementType")
local ESpiderSwingMoveState = import("ESpiderSwingMoveState")
local ESurviveWeaponPropSlot = import("ESurviveWeaponPropSlot")
local EParachuteState = import("EParachuteState")
local EMovementMode = import("EMovementMode")
local EStateType = import("EStateType")
local ESTEPoseState = import("ESTEPoseState")
local EGameModeType = import("EGameModeType")
local STExtraGameStateBase = import("STExtraGameStateBase")
local UKismetSystemLibrary = import("KismetSystemLibrary")
local USTExtraBlueprintFunctionLibrary = import("STExtraBlueprintFunctionLibrary")
local MatchModeIds = require("GameLua.Mod.BaseMod.GamePlay.Config.MatchModeIdsConfig")
local GameplayData = require("GameLua.GameCore.Data.GameplayData")
local GamePlayTools = require("GameLua.Mod.BaseMod.Common.GamePlayTools")
local Lobby_Main_Wifi_UIBP = require("client.slua.umg.lobby.Main.Lobby_Main_Wifi_UIBP")
local IngamePhoneStateUI = require("GameLua.Mod.Library.Client.UI.IngamePhoneStateUI")
local BTN_BP = "/Game/UMG/UI_BP/Common/BaseComponent/CommonBaseComponent_TextButton_UIBP.CommonBaseComponent_TextButton_UIBP"
local EnemyCounterWidget = nil

_G.AimTouchVisCache = {}

function BRPlayerCharacterBase:ctor()
end

function BRPlayerCharacterBase:_PostConstruct()
  BRPlayerCharacterBase.__super._PostConstruct(self)
  self:InitAddSpecialMoveInfo()
  self.bCanNearDeathGiveup = true
  print(bWriteLog and "BRPlayerCharacterBase:_PostConstruct bCanNearDeathGiveup true")
end

function BRPlayerCharacterBase:ReceiveBeginPlay()
  BRPlayerCharacterBase.__super.ReceiveBeginPlay(self)
  self:AddControlEvent(self, "MovementModeChangedDelegate", self.HandleOnMovementModeChangedNew, self)
  if self:HasAuthority() and self:CheckAddCheckFallingDistanceComponent() then
    local CheckFallingDistanceComponent_C = import("CheckFallingDistanceComponent")
    if slua.isValid(CheckFallingDistanceComponent_C) and not slua.isValid(self:GetComponentByClass(CheckFallingDistanceComponent_C)) then
      print(bWriteLog and "BRPlayerCharacterBase:ReceiveBeginPlay Add CheckFallingDistanceComponent")
      Game:AddComponent(CheckFallingDistanceComponent_C, self, "CheckFallingDistanceComponent")
    end
  end
  if slua.isValid(self.STCharacterMovement) then
    self.STCharacterMovement.bPositiveBlowUp = true
  end
  if self.Role == ENetRole.ROLE_AutonomousProxy then
    self:AddControlEvent(self, "OnPawnStateDisabled", self.OnPawnStateChange, self)
    self:AddControlEvent(self, "OnPawnStateEnabled", self.OnPawnStateChange, self)
    self:AddControlEventConditionOnly(self, "OnAttrChangeEventDelegate", {
      AttrName = {
        "bCanSelfRescue"
      }
    }, self.CharacterAttrChangeEvent, self)
  end
  if Client then
    printf(bWriteLog and "BRPlayerCharacterBase:ReceiveBeginPlay, PlayerKey:%u ", self.PlayerKey)
    GameplayData.AddCharacter(self.Object)
  else
    self:AddCommonEventWithConditions(EVENTTYPE_INGAME_NORMAL, EVENTID_GAME_MODE_STATE_CHANGE, {
      [1] = "FinishedState"
    }, self.HandleFinishedState, self)
  end
end

function BRPlayerCharacterBase:HandleOnAttachedToVehicle(uVehicle)
  if not slua.isValid(uVehicle) then
    return
  end
  print(bWriteLog and string.format("BRPlayerCharacterBase:HandleOnAttachedToVehicle", Game:GetObjName(uVehicle)))
  if self.Role == ENetRole.ROLE_SimulatedProxy then
    self:ClearAttachToVehicleTimer()
    self.nUpdatePlayerAttachToVehicleCount = 0
    self.nUpdatePlayerAttachToVehicleTimer = self:AddGameTimer(5, true, 
function()
      if slua.isValid(self.Object) and slua.isValid(uVehicle) then
        self:UpdatePlayerAttachToVehicle(uVehicle)
      end
    end)
    self.nFixMeshContainerTimer = self:AddGameTimer(3, true, 
function()
      if slua.isValid(self.Object) and slua.isValid(uVehicle) then
        self:FixMeshContainerOffsetIfNeeded(uVehicle)
      end
    end)
  end
end

function BRPlayerCharacterBase:HandleOnDetachedFromVehicle(uLastVehicle)
  if not slua.isValid(uLastVehicle) then
    return
  end
  print(bWriteLog and "BRPlayerCharacterBase:HandleOnDetachedFromVehicle", uLastVehicle)
  if self.Role == ENetRole.ROLE_SimulatedProxy then
    self:ClearAttachToVehicleTimer()
    self.nUpdatePlayerAttachToVehicleCount = 0
  end
end

function BRPlayerCharacterBase:UpdatePlayerAttachToVehicle(uVehicle)
  if not slua.isValid(self.Object) or not slua.isValid(uVehicle) then
    return
  end
  if not slua.isValid(self.CapsuleComponent) or not slua.isValid(self.Mesh) or not slua.isValid(self.MeshContainer) then
    return
  end
  if not slua.isValid(self:GetCurrentVehicle()) then
    return
  end
  if Game:IsDriver(self.Object) then
    return
  end
  if not self.nUpdatePlayerAttachToVehicleCount then
    self.nUpdatePlayerAttachToVehicleCount = 0
  end
  local ESTEPoseState = import("ESTEPoseState")
  local bStand = self.PoseState == ESTEPoseState.Stand
  local uActorRelativeLocation = self.CapsuleComponent:GetRelativeTransform():GetLocation()
  local uMeshRelativeLocation = self.Mesh:GetRelativeTransform():GetLocation()
  local uMeshContainerRelativeLocationZ = self.MeshContainer:GetRelativeTransform():GetLocation().Z
  local nCapsuleRadius = self.CapsuleComponent:GetScaledCapsuleRadius()
  local nCapsuleHalfHeight = self.CapsuleComponent:GetScaledCapsuleHalfHeight()
  local uMeshContainerExpectedZ = -1 * self.StandHalfHeight
  local nExpectedCapsuleRadius = self.StandRadius
  local nExpectedCapsuleHalfHeight = self.StandHalfHeight
  local uMeshExpectedRL = FVector(0, 0, 0)
  local uActorExpectedRL = FVector(0, 0, self.StandHalfHeight)
  local nTolerance = 1.0
  local bCapsuleRLCorrect = uActorRelativeLocation:Equals(uActorExpectedRL, nTolerance)
  local bMeshRLCorrect = uMeshRelativeLocation:Equals(uMeshExpectedRL, nTolerance)
  local bMeshContainerRLCorrect = nTolerance > math.abs(uMeshContainerRelativeLocationZ - uMeshContainerExpectedZ)
  local bCapsuleRadiusCorrect = nTolerance > math.abs(nCapsuleRadius - nExpectedCapsuleRadius)
  local bCapsuleHalfHeightCorrect = nTolerance > math.abs(nCapsuleHalfHeight - nExpectedCapsuleHalfHeight)
  local bAllCorrect = bStand and bCapsuleRLCorrect and bMeshRLCorrect and bMeshContainerRLCorrect and bCapsuleRadiusCorrect and bCapsuleHalfHeightCorrect
  if not bAllCorrect then
    self.nUpdatePlayerAttachToVehicleCount = self.nUpdatePlayerAttachToVehicleCount + 1
  else
    self.nUpdatePlayerAttachToVehicleCount = 0
  end
  print(bWriteLog and string.format("BRPlayerCharacterBase:UpdatePlayerAttachToVehicle PlayerKey:%s. bAllCorrect=%s Check Result:%d %d %d %d %d %d, Count:%d", tostring(self.PlayerKey), tostring(bAllCorrect), bStand and 1 or 0, bCapsuleRLCorrect and 1 or 0, bMeshRLCorrect and 1 or 0, bMeshContainerRLCorrect and 1 or 0, bCapsuleRadiusCorrect and 1 or 0, bCapsuleHalfHeightCorrect and 1 or 0, self.nUpdatePlayerAttachToVehicleCount))
  if self.nUpdatePlayerAttachToVehicleCount >= 3 and not bAllCorrect then
    local GameplayData = require("GameLua.GameCore.Data.GameplayData")
    local uPlayerController = GameplayData.GetPlayerController()
    if uPlayerController.ReportCrashKitFeature and uPlayerController.ReportCrashKitFeature.ReportCharacterAttachedOnVehicleException then
      local sReportInfo = string.format("VehicleShapeType:%s PlayerKey:%s. Check Result:%d %d %d %d %d %d. Capsule.RelativeLoc:%s Capsule.Radius:%s Capsule.HalfHeight:%s Mesh.RelativeLoc:%s MeshContainer.RelativeLocZ:%s", tostring(uVehicle.VehicleShapeType), tostring(self.PlayerKey), bStand and 1 or 0, bCapsuleRLCorrect and 1 or 0, bMeshRLCorrect and 1 or 0, bMeshContainerRLCorrect and 1 or 0, bCapsuleRadiusCorrect and 1 or 0, bCapsuleHalfHeightCorrect and 1 or 0, uActorRelativeLocation:ToString(), tostring(nCapsuleRadius), tostring(nCapsuleHalfHeight), uMeshRelativeLocation:ToString(), tostring(uMeshContainerRelativeLocationZ))
      uPlayerController.ReportCrashKitFeature:ReportCharacterAttachedOnVehicleException(sReportInfo)
    end
    self.nUpdatePlayerAttachToVehicleCount = 0
  end
end

function BRPlayerCharacterBase:FixMeshContainerOffsetIfNeeded(uVehicle)
  if not slua.isValid(self.Object) or not slua.isValid(uVehicle) then
    return
  end
  if not slua.isValid(self.MeshContainer) then
    return
  end
  if not slua.isValid(self:GetCurrentVehicle()) then
    return
  end
  if Game:IsDriver(self.Object) then
    return
  end
  local nTolerance = 1.0
  local uMeshContainerExpectedZ = -1 * self.StandHalfHeight
  local uMeshContainerRelativeLocationZ = self.MeshContainer:GetRelativeTransform():GetLocation().Z
  if nTolerance <= math.abs(uMeshContainerRelativeLocationZ - uMeshContainerExpectedZ) then
    print(bWriteLog and string.format("BRPlayerCharacterBase:FixMeshContainerOffsetIfNeeded PlayerKey:%s. SetMeshContainerOffsetZ from:%s to:%s", tostring(uMeshContainerExpectedZ), tostring(uMeshContainerExpectedZ)))
    self:SetMeshContainerOffsetZ(uMeshContainerExpectedZ)
  end
end

function BRPlayerCharacterBase:ClearAttachToVehicleTimer()
  if self.nUpdatePlayerAttachToVehicleTimer then
    self:RemoveGameTimer(self.nUpdatePlayerAttachToVehicleTimer)
    self.nUpdatePlayerAttachToVehicleTimer = nil
  end
  if self.nFixMeshContainerTimer then
    self:RemoveGameTimer(self.nFixMeshContainerTimer)
    self.nFixMeshContainerTimer = nil
  end
end

function BRPlayerCharacterBase:CharacterAttrChangeEvent(uPawn, AttrName, AttrVal)
  BRPlayerCharacterBase.__super.CharacterAttrChangeEvent(self, uPawn, AttrName, AttrVal)
  if self.Object ~= uPawn then
    return
  end
  if self.Role == ENetRole.ROLE_AutonomousProxy and AttrName == "bCanSelfRescue" then
    local uPlayerController = self:GetPlayerControllerSafety()
    if slua.isValid(uPlayerController) then
      uPlayerController:BroadcastUIMessage("UIMsg_CanSelfRescue", 0, "", "")
    end
  end
end

function BRPlayerCharacterBase:OnPawnStateChange(PawnState)
  print("BRPlayerCharacterBase:OnPawnStateChange:", PawnState)
  if PawnState == EPawnState.SwitchPP then
    local uPlayerController = self:GetPlayerControllerSafety()
    if slua.isValid(uPlayerController) then
      uPlayerController:BroadcastUIMessage("UIMsg_FPPModeChange", 0, "", "")
    end
  end
end

function BRPlayerCharacterBase:HandleFinishedState()
  print(bWriteLog and "BRPlayerCharacterBase:HandleFinishedState", self.STCharacterMovement)
  if slua.isValid(self.STCharacterMovement) and self.STCharacterMovement.SetDynamicSimpleQueryConfigDisable then
    local EDynamicSimpleQueryConfigDisableMask = import("EDynamicSimpleQueryConfigDisableMask")
    self.STCharacterMovement:SetDynamicSimpleQueryConfigDisable(EDynamicSimpleQueryConfigDisableMask.Bit0, true)
  end
end

function BRPlayerCharacterBase:CheckAddCheckFallingDistanceComponent()
  if CGameMode and CGameMode.GameModeType and CGameState and CGameState.GameModeID then
    local GameModeType = CGameMode.GameModeType
    local GameModeID = tonumber(CGameState.GameModeID)
    local bModeTypeSatisfy = GameModeType == EGameModeType.ETypicalGameMode or GameModeType == EGameModeType.EFourInOneGameMode or GameModeType == EGameModeType.EHeavyWeaponGameMode
    local bModeIDSatisfy = not MatchModeIds[GameModeID]
    print(bWriteLog and bWriteLog and "BRPlayerCharacterBase:CheckAddCheckFallingDistanceComponent:", GameModeType, GameModeID, bModeTypeSatisfy, bModeIDSatisfy)
    return bModeTypeSatisfy and bModeIDSatisfy
  end
  return false
end

function BRPlayerCharacterBase:LuaHandleParachuteStateChanged(LastParachuteState, NewParachuteState)
  BRPlayerCharacterBase.__super.LuaHandleParachuteStateChanged(self, LastParachuteState, NewParachuteState)
  if not Client then
    local uCurrentPlayerControl = self:GetPlayerControllerSafety()
    if slua.isValid(uCurrentPlayerControl) and uCurrentPlayerControl.CheckParachuteOpenFeature then
      if NewParachuteState == EParachuteState.PS_Opening then
        if uCurrentPlayerControl.CheckParachuteOpenFeature.SatrtCheckShowParachuteCloseUI then
          uCurrentPlayerControl.CheckParachuteOpenFeature:SatrtCheckShowParachuteCloseUI()
        end
      elseif NewParachuteState == EParachuteState.PS_None then
        if uCurrentPlayerControl.CheckParachuteOpenFeature.RecoverParachuteOpenParam then
          uCurrentPlayerControl.CheckParachuteOpenFeature:RecoverParachuteOpenParam()
        end
        if uCurrentPlayerControl.CheckParachuteOpenFeature.ClearTimerAndState then
          uCurrentPlayerControl.CheckParachuteOpenFeature:ClearTimerAndState()
        end
      end
    end
  end
end

function BRPlayerCharacterBase:OnLanded()
  printf("BRPlayerCharacterBase:OnLanded PlayerKey:%d", self.PlayerKey)
  if self.HandleOnLanded then
    self:HandleOnLanded(-1)
  end
  if not Client then
    local uCurrentPlayerControl = self:GetPlayerControllerSafety()
    if slua.isValid(uCurrentPlayerControl) and uCurrentPlayerControl.CheckParachuteOpenFeature then
      if uCurrentPlayerControl.CheckParachuteOpenFeature.ClearTimerAndState then
        uCurrentPlayerControl.CheckParachuteOpenFeature:ClearTimerAndState()
      end
      if uCurrentPlayerControl.CheckParachuteOpenFeature.ResetCheckShowUI then
        uCurrentPlayerControl.CheckParachuteOpenFeature:ResetCheckShowUI()
      end
    end
  end
end

function BRPlayerCharacterBase:ReceiveEndPlay(EndPlayReason)
  BRPlayerCharacterBase.__super.ReceiveEndPlay(self, EndPlayReason)
  if Client then
    GameplayData.RemoveCharacter(self.Object)
  end
end

function BRPlayerCharacterBase:IsWarGameMode()
  local uGameState = GameplayData:GetGameState()
  if slua.isValid(uGameState) and Game:IsClassOf(uGameState, STExtraGameStateBase) then
    return uGameState.GameModeType == EGameModeType.EWarGameMode
  else
    return false
  end
end

function BRPlayerCharacterBase:BPOnRecycled()
  print(bWriteLog and string.format("%s BPOnRecycled()", Game:GetPlainName(self.Object)))
  if Client then
    self:ResetMeshRelativeLocationAndRotation()
  end
end

function BRPlayerCharacterBase:BPOnRespawned()
  print(bWriteLog and string.format("%s BPOnRespawned()", Game:GetPlainName(self.Object)))
  if Client then
    self:ResetMeshRelativeLocationAndRotation()
  end
end

function BRPlayerCharacterBase:ReceiveOnRecycle()
  print(bWriteLog and string.format("%s IReusable:ReceiveOnRecycle()", Game:GetPlainName(self.Object)))
  if Client then
    self:ResetMeshRelativeLocationAndRotation()
    GameplayData.RemoveCharacter(self.Object)
  end
end

function BRPlayerCharacterBase:ReceiveOnSpawn()
  print(bWriteLog and string.format("%s IReusable:ReceiveOnSpawn()", Game:GetPlainName(self.Object)))
  if Client then
    self:ResetMeshRelativeLocationAndRotation()
    GameplayData.AddCharacter(self.Object)
  end
end

function BRPlayerCharacterBase:ResetMeshRelativeLocationAndRotation()
  if Game:IsValid(self.Object) and Game:IsValid(self.Mesh) then
    local uDefaultMeshRot = FRotator(0, -90, 0)
    local uDefaultMeshRelativeLoc = FVector(0, 0, 0)
    if self.Mesh.K2_SetRelativeRotation then
      self.Mesh:K2_SetRelativeRotation(uDefaultMeshRot, false, nil, false)
    end
    self:CacheInitialMeshOffset(uDefaultMeshRelativeLoc, uDefaultMeshRot)
    local vRelativeRot = self.Mesh.RelativeRotation
    local vBaseRotationOffset = self.BaseRotationOffset
    local vBaseRotation = Game:QuatToRotator(vBaseRotationOffset)
    print(bWriteLog and bWriteLog and string.format("%s ResetMeshRelativeLocationAndRotation() Mesh.RelativeRotation: %s %s %s   Pawn.BaseRotationOffset:%s %s %s ", Game:GetPlainName(self.Object), tostring(vRelativeRot.Pitch), tostring(vRelativeRot.Yaw), tostring(vRelativeRot.Roll), tostring(vBaseRotation.Pitch), tostring(vBaseRotation.Yaw), tostring(vBaseRotation.Roll)))
  end
end

function BRPlayerCharacterBase:HandleOnMovementModeChangedNew()
  print(bWriteLog and "BRPlayerCharacterBase:HandleOnMovementModeChanged11")
  if Game:IsValid(self.STCharacterMovement) and self.STCharacterMovement.MovementMode == EMovementMode.MOVE_Swimming and self:CheckBaseIsMoveable() then
    print(bWriteLog and "BRPlayerCharacterBase:HandleOnMovementModeChanged22")
    self.CharacterMovement:SetBase(nil, "", true)
  end
  if self.Role == ENetRole.ROLE_AutonomousProxy and Game:IsValid(self.STCharacterMovement) and self.STCharacterMovement.MovementMode == EMovementMode.MOVE_Walking and UIManager.UI_Config_InGame.ParachuteOpenUI then
    print(bWriteLog and "BRPlayerCharacterBase:HandleOnMovementModeChangedNew CloseUI")
    UIManager.CloseUI(UIManager.UI_Config_InGame.ParachuteOpenUI)
  end
end

function BRPlayerCharacterBase:BPOnMissPlayerDamageRecord()
end

function BRPlayerCharacterBase:PreAttachedToVehicle()
  local IsDS = UKismetSystemLibrary.IsDedicatedServer(self)
  if not IsDS then
    return
  end
  local MainPlayerController = self:GetPlayerControllerSafety()
  if not slua.isValid(MainPlayerController) then
    return
  end
  local CharacterAvatarComp2_BP = self.CharacterAvatarComp2_BP
  if not slua.isValid(CharacterAvatarComp2_BP) then
    return
  end
  local CommerAvatarDataUtil = require("GameLua.Activity.Commercialize.GamePlay.CommerAvatarDataUtil")
  local changedVehicleId = CommerAvatarDataUtil:ChangeVehicleSkinByClothes(MainPlayerController, CharacterAvatarComp2_BP)
  local ESTExtraVehicleShapeType = import("ESTExtraVehicleShapeType")
  if changedVehicleId then
    local UAvatarUtils = import("AvatarUtils")
    if UAvatarUtils.GetVehicleShapeBySkinID(changedVehicleId) == ESTExtraVehicleShapeType.VST_Horse then
      local uCurPlayerState = self:GetPlayerStateSafety()
      if slua.isValid(uCurPlayerState) then
        print(bWriteLog and "  BRPlayerCharacterBase:PreAttachedToVehicle. changedVehicleId: " .. tostring(changedVehicleId))
        uCurPlayerState:AddGeneralCount(468, 1, false)
      end
    end
  end
end
BRPlayerCharacterBase.ClientRPC.ClientRPC_TriggerHighlightMoment = {
  Reliable = true,
  Params = {
    UEnums.EPropertyClass.UInt32,
    UEnums.EPropertyClass.UInt32
  }
}

function BRPlayerCharacterBase:ClientRPC_TriggerHighlightMoment(Type, Param)
  print(bWriteLog and string.format("BRPlayerCharacterBase:ClientRPC_TriggerHighlightMoment Type = %d, Param = %s", Type, Param))
  EventSystem:postEvent(EVENTTYPE_INGAME, EVENTID_INGAME_TRIGGER_HIGHLIGHT_MOMENT, Type, Param)
end

function BRPlayerCharacterBase:ParachuteJump()
  local uPlayerController = self:GetControllerSafety()
  if slua.isValid(uPlayerController) then
    if not self:GetEnsure() then
      if uPlayerController:GetCurrentStateType() ~= EStateType.State_ParachuteJump and uPlayerController:GetCurrentStateType() ~= EStateType.State_ParachuteOpen then
        self:SwitchPoseState(ESTEPoseState.Stand, true, true, true, false)
        uPlayerController:ReInitParachuteItem()
        uPlayerController:ServerChangeStatePC(EStateType.State_ParachuteJump)
      end
      print(bWriteLog and "BRPlayerCharacterBase:ParachuteJump over")
    else
      EventSystem:postEvent(EVENTTYPE_INGAME_NORMAL, EVENTID_AI_CALL_PARACHUTE_JUMP, self.Object)
      print(bWriteLog and "BRPlayerCharacterBase:ParachuteJump AI JUMP over, Loc=", tostring(self:K2_GetActorLocation():ToString()))
    end
  end
end

function BRPlayerCharacterBase:OnMovementBaseChangedEvent(uCharacter, uNewMovementBase, uOldMovementBase)
  if uCharacter ~= self.Object then
    return
  end
  print(bWriteLog and string.format("BRPlayerCharacterBase:OnMovementBaseChangedEvent %s, Base: %s -> %s", uCharacter, uOldMovementBase, uNewMovementBase))
  local MedievalCrane = self:GetMedievalCraneFromBase(uNewMovementBase)
  if MedievalCrane and MedievalCrane.AddCharacter then
    MedievalCrane:AddCharacter(self.Object)
  else
    MedievalCrane = self:GetMedievalCraneFromBase(uOldMovementBase)
    if MedievalCrane and MedievalCrane.RemoveCharacter then
      MedievalCrane:RemoveCharacter(self.Object)
    end
  end
end

function BRPlayerCharacterBase:GetMedievalCraneFromBase(Base)
  if not slua.isValid(Base) or not Base.GetOwner then
    return
  end
  local Lifter = Base:GetOwner()
  if not slua.isValid(Lifter) then
    return
  end
  if not Lifter.AddCharacter then
    return
  end
  return Lifter
end

function BRPlayerCharacterBase:CheckForbidFlaregun()
  local uPlayerState = self:GetPlayerStateSafety()
  if not slua.isValid(uPlayerState) then
    return false
  end
  if uPlayerState.CanUseFlaregun == false and self:IsLocallyControlled() then
    local uPlayerController = self:GetPlayerControllerSafety()
    if slua.isValid(uPlayerController) then
      uPlayerController:DisplayGameTipWithMsgID(48532)
    end
  end
  return not uPlayerState.CanUseFlaregun
end

function BRPlayerCharacterBase:ServerRPC_NearDeathGiveupRescue()
  self:HandleNearDeathGiveupRescue()
end

function BRPlayerCharacterBase:HandleNearDeathGiveupRescue()
  local uNearDeathComp = self.NearDeatchComponent
  if self:IsNearDeath() and slua.isValid(uNearDeathComp) and self.bCanNearDeathGiveup == true then
    local uPlayerState = self:GetPlayerStateSafety()
    if slua.isValid(uPlayerState) then
      uPlayerState:AddGeneralCount(1613, 1, false)
    end
    uNearDeathComp:TriggerGotoDieExplictly(self.Object)
  end
end

function BRPlayerCharacterBase:RPC_Server_GmPlayAction(actionId)
  log(bWriteLog and "  BRPlayerCharacterBase:RPC_Server_GmPlayAction.  actionId: " .. tostring(actionId))
  if USTExtraBlueprintFunctionLibrary.IsDevelopment() then
    log(bWriteLog and "  BRPlayerCharacterBase:RPC_Server_GmPlayAction. IsDevelopment actionId: " .. tostring(actionId))
    self:MulticastRPC_GmPlayAction(actionId)
  end
end

function BRPlayerCharacterBase:MulticastRPC_GmPlayAction(actionId)
  if not Client then
    return
  end
  log(bWriteLog and "  BRPlayerCharacterBase:MulticastRPC_GmPlayAction.  actionId: " .. tostring(actionId))
  local uPlayEmoteComp = self:GetPlayEmoteComponent()
  if not slua.isValid(uPlayEmoteComp) then
    return
  end
  local LogFilter = require("common.log_filter")
  LogFilter.SetLogTreeEnable(true)
  local animCfg = CDataTable.GetTableData("EmoteBPTable", actionId)
  if not animCfg then
    return
  end
  local handlePath = animCfg.Path
  local EmoteHandleAsset = slua.loadObject(handlePath)
  local assetsArray = slua.Array(UEnums.EPropertyClass.Struct, import("/Script/CoreUObject.SoftObjectPath"))
  local handle = EmoteHandleAsset()
  uPlayEmoteComp:OnLoadEmoteAssetBegin(handle, actionId, assetsArray, "")
  log(bWriteLog and "  BRPlayerCharacterBase:MulticastRPC_GmPlayAction. assetsArray:Num(): " .. tostring(assetsArray:Num()))
  local tb = FuncUtil.LuaArrayToTable(assetsArray)
  local asset_util = require("common.asset_util")
  local loadLater = function()
    uPlayEmoteComp:OnLoadEmoteAssetEnd(handle, actionId, 0)
  end
  asset_util.GetAssetsArrayAsyncParallel(tb, loadLater)
end

function BRPlayerCharacterBase:RPC_Client_SetShouldCheckPassWall(bServerSyncShouldCheckPassWall)
  print(bWriteLog and "BRPlayerCharacterBase:RPC_Client_SetShouldCheckPassWall " .. tostring(bServerSyncShouldCheckPassWall))
  if slua.isValid(self.ParachuteComponent) then
    self.ParachuteComponent.bServerSyncShouldCheckPassWall = bServerSyncShouldCheckPassWall
  end
end

function BRPlayerCharacterBase:OnPlayerEnterCarryBoxState()
  self.Super:OnPlayerEnterCarryBoxState()
  local CharName = self:GetPlayerNameSafety()
  print(bWriteLog and string.format("DeadBoxLog BRPlayerCharacterBase:OnPlayerEnterCarryBoxState Role:%s PlayerKey:%s Name:%s", tostring(self.Role), tostring(self.PlayerKey), tostring(CharName)))
  if self.CarryDeadBoxFeature then
    self.CarryDeadBoxFeature:OnPlayerEnterCarryBoxState()
  end
end

function BRPlayerCharacterBase:OnPlayerLeaveCarryBoxState(bInIsInterrupt)
  self.Super:OnPlayerLeaveCarryBoxState(bInIsInterrupt)
  local CharName = self:GetPlayerNameSafety()
  print(bWriteLog and string.format("DeadBoxLog BRPlayerCharacterBase:OnPlayerLeaveCarryBoxState Role:%s PlayerKey:%s Name:%s bInIsInterrupt:%s", tostring(self.Role), tostring(self.PlayerKey), tostring(CharName), tostring(bInIsInterrupt)))
  if self.CarryDeadBoxFeature then
    self.CarryDeadBoxFeature:OnPlayerLeaveCarryBoxState(bInIsInterrupt)
  end
end

function BRPlayerCharacterBase:ServerRPC_CarryDeadBox(uInDeadBox)
  if slua.isValid(uInDeadBox) and Game:IsClassOf(uInDeadBox, import("/Script/ShadowTrackerExtra.PlayerTombBox")) and self.CarryDeadBoxFeature then
    self.CarryDeadBoxFeature:CarryDeadBox(uInDeadBox)
  end
end

function BRPlayerCharacterBase:SetAreaID(AreaID)
  self:SetAttrValue("AreaID", AreaID, -1)
end

function BRPlayerCharacterBase:GetAreaID()
  return math.floor(self:GetAttrValue("AreaID") + 0.5)
end

function BRPlayerCharacterBase:CannotChangeIntoPetSpectator()
  print(bWriteLog and "BRPlayerCharacterBase:CannotChangeIntoPetSpectator")
  return self.bCannotChangeIntoPetSpectator
end

function BRPlayerCharacterBase:DoModChangeToBT()
  print(bWriteLog and string.format("BRPlayerCharacterBase:DoModChangeToBT, PlayerKey=%s", tostring(self.PlayerKey)))
  if self:HasState(EPawnState.SpecialSuit) then
    self:TriggerEntrySkillWithID(4301101, true)
    print(bWriteLog and string.format("BRPlayerCharacterBase:DoModChangeToBT, PlayerKey=%s, HasState(EPawnState.SpecialSuit)", tostring(self.PlayerKey)))
  end
end

function BRPlayerCharacterBase:SwitchCameraToParachuteOpening()
  print(bWriteLog and "BRPlayerCharacterBase:SwitchCameraToParachuteOpening")
  self.Super:SwitchCameraToParachuteOpening()
  if self.ParachuteFormation and self.ParachuteFormation.ShouldApplyFormationCamera and self.ParachuteFormation:ShouldApplyFormationCamera() then
    self.ParachuteFormation:OverlayFormationCameraParams()
    print(bWriteLog and "BRPlayerCharacterBase:SwitchCameraToParachuteOpening - Formation camera overlaid")
  end
end

function BRPlayerCharacterBase:SwitchCameraToParachuteFalling()
  print(bWriteLog and "BRPlayerCharacterBase:SwitchCameraToParachuteFalling")
  self.Super:SwitchCameraToParachuteFalling()
  if self.ParachuteFormation and self.ParachuteFormation.ShouldApplyFormationCamera and self.ParachuteFormation:ShouldApplyFormationCamera() then
    self.ParachuteFormation:OverlayFormationCameraParams()
    print(bWriteLog and "BRPlayerCharacterBase:SwitchCameraToParachuteFalling - Formation camera overlaid")
  end
end

function BRPlayerCharacterBase:SwitchCameraToNormal()
  print(bWriteLog and "BRPlayerCharacterBase:SwitchCameraToNormal")
  self.Super:SwitchCameraToNormal()
  if self.ParachuteFormation and self.ParachuteFormation.OnLandingClearFormationCamera then
    self.ParachuteFormation:OnLandingClearFormationCamera()
  end
end

function BRPlayerCharacterBase:SwitchWeaponCheck(Slot, IgnoreState)
  if self:HasState(EPawnState.AttachToOther) then
    local Weapon = self:GetWeaponBySlot(Slot)
    if slua.isValid(Weapon) then
      local WeaponID = Weapon:GetWeaponID()
      local AttachToOtherConfig = GamePlayTools.GetCurrentConfig("AttachToOtherConfig")
      if AttachToOtherConfig and AttachToOtherConfig.CheckIsWeaponInBlackList and AttachToOtherConfig.CheckIsWeaponInBlackList(WeaponID) then
        print(bWriteLog and "BRPlayerCharacterBase:SwitchWeaponCheck not allow switch weapon in AttachToOther, WeaponID: " .. tostring(WeaponID))
        local uPlayerController = self:GetPlayerControllerSafety()
        if Client and slua.isValid(uPlayerController) and uPlayerController.Role == ENetRole.ROLE_AutonomousProxy then
          uPlayerController:DisplayGameTipWithMsgID(47306)
        end
        return false
      end
    end
  end
  if self:HasState(EPawnState.WebSwing) and Slot ~= ESurviveWeaponPropSlot.SWPS_None and slua.isValid(self.STCharacterMovement) then
    local SpiderSwingObj = self.STCharacterMovement:GetSpecialMoveObjBySpecialMoveType(ESpecialMovementType.SPECIAL_MOVE_SpiderSwing)
    if slua.isValid(SpiderSwingObj) then
      local nCurState = SpiderSwingObj:GetCurMoveState()
      if nCurState == ESpiderSwingMoveState.Launching or nCurState == ESpiderSwingMoveState.Swinging then
        print(bWriteLog and "BRPlayerCharacterBase:SwitchWeaponCheck blocked by SpiderSwing state: " .. tostring(nCurState))
        return false
      end
    end
  end
  return self.Super:SwitchWeaponCheck(Slot, IgnoreState)
end

local VICTORY_DANCE_FX_MAP = {
  [12219601] = 22010089
}

function ResolveEmoteResID(ItemID)
  local FxID = VICTORY_DANCE_FX_MAP[ItemID]
  if not FxID or FxID == ItemID then
    return ItemID
  end
  local model_util = require("client.common.model_util")
  local FxBPID = model_util.GetBPID(FxID)
  local ResID = ItemID
  if FxBPID and 0 < FxBPID and model_util.IsBattleItemHandleExist("Emote", FxBPID, false, false) then
    ResID = FxID
  end
  print(bWriteLog and string.format("BRPlayerCharacterBase 11 ResolveEmoteResID ItemID:%s, FxID:%s, FxBPID:%s, ResID:%s", tostring(ItemID), tostring(FxID), tostring(FxBPID), tostring(ResID)))
  return ResID
end

function BRPlayerCharacterBase:GetEmoteHandlePath(ItemID)
  local ResID = ResolveEmoteResID(ItemID)
  if self.Super then
    return self.Super:GetEmoteHandlePath(ResID)
  end
  local model_util = require("client.common.model_util")
  local BPID = model_util.GetBPID(ResID)
  if not BPID or BPID <= 0 then
    return ""
  end
  return model_util.GetPath("Emote", BPID, false, false) or ""
end

function BRPlayerCharacterBase:GetEmoteHandle(ItemID)
  local ResID = ResolveEmoteResID(ItemID)
  if self.Super then
    return self.Super:GetEmoteHandle(ResID)
  end
  local model_util = require("client.common.model_util")
  local BPID = model_util.GetBPID(ResID)
  if not BPID or BPID <= 0 then
    return nil
  end
  local HandleClass = model_util.GetClass("Emote", BPID, false, false)
  if not HandleClass then
    return nil
  end
  local Handle = HandleClass()
  if not slua.isValid(Handle) then
    return nil
  end
  return Handle
end


-- ==============================================================================
-- ============================ START FULL LOGIC MOD =============================
-- ==============================================================================

-- STATIC VARIABLES
local C_GREEN = {R=0, G=255, B=0, A=255}
local C_RED = {R=255, G=0, B=0, A=255}
local C_CYAN = {R=0, G=255, B=255, A=255}
local C_YELLOW = {R=255, G=255, B=0, A=255}
local C_WHITE = {R=255, G=255, B=255, A=255}
local C_BLUE_TEXT = {R=0, G=200, B=255, A=255}
local SCALE_COLOR_V2 = {R=3, G=3, B=0, A=0}

-- ========================================== 
-- CONFIG
-- ========================================== 
_G.ZenXAHMADConfig = _G.ZenXAHMADConfig or {
    EspNameHP = false,
    EspDistance = false,
    EspWeapon = false,
    EspBomMaster = false,
    EspVehicle = false,
    EspEnemyCounter = false,
    NoRecoil = false,
    Crosshair = false,
    XHit = false,
    CustomMagicBullet = false,
    MagicHead = 1.0,
    MagicBody = 1.0,
    MagicLegs = 1.0,
    IpadView = false,
    IPadFov = 110,
    BlackSky = false,
    WallHack = false,
    ModSkin = false,
    AimTouchEnable = false,
    AimTouchHipIgKnock = false,
    AimTouchHipIgBot = false,
    AimTouchHipVisCheck = false,
    AimTouchHipfire = false,
    AimTouchScopeAll = false,
    AimTouchScopeIgKnock = false,
    AimTouchScopeIgBot = false,
    AimTouchScopeVisCheck = false,
    AimTouchScopeSniper = false,
    AimTouchSniperIgKnock = false,
    AimTouchSniperIgBot = false,
    AimTouchSniperVisCheck = false,
    AimTouchSG = false,
    AimTouchSGAutoFire = false,
    AimTouchSGIgKnock = false,
    AimTouchSGIgBot = false,
    AimTouchSGVisCheck = false,
}

_G.ZenXAHMAD = _G.ZenXAHMAD or {
    LoopToken = 0, 
    NativeESPReady = false,
    TrackedMarks = {},
    EnemyMarks = {},
    PrevGraphicsState = {},
    IsAutoFiring = false,
    GraphicsUnlocked = false,
    
    CustomTextData = {
        MagicHead = 1.0,
        MagicBody = 1.0,
        MagicLegs = 1.0,
        IPadFov = 110,
        AimTouchHipPrio = 1,
        AimTouchHipBone = 1,
        AimTouchHipCond = 1,
        AimTouchHipSpeed = 100,
        AimTouchHipFOV = 100,
        AimTouchHipDist = 250,
        AimTouchSGPrio = 1,
        AimTouchSGBone = 2,
        AimTouchSGCond = 1,
        AimTouchSGSpeed = 80,
        AimTouchSGFOV = 40,
        AimTouchSGDist = 30,
        AimTouchScopePrio = 1,
        AimTouchScopeBone = 1,
        AimTouchScopeCond = 2,
        AimTouchScopeSpeed = 100,
        AimTouchScopeFOV = 100,
        AimTouchScopeDist = 300,
        AimTouchScopePred = 30,
        AimTouchScopeRecoil = 19,
        AimTouchSniperPrio = 1,
        AimTouchSniperBone = 1,
        AimTouchSniperCond = 2,
        AimTouchSniperSpeed = 100,
        AimTouchSniperFOV = 100,
        AimTouchSniperDist = 400,
        AimTouchSniperPred = 30
    }
}

-- ============================================================
-- AUTO CONFIG SAVE / LOAD
-- ============================================================

local CONFIG_FILE = "/storage/emulated/0/Android/data/com.tencent.ig/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/ZenXAHMADConfig.lua"

local function SaveZenXAHMADConfig()
    pcall(function()
        local f = io.open(CONFIG_FILE, "w")
        if not f then return end
        f:write("return {\n")
        f:write("ZenXAHMADConfig = {\n")
        for k, v in pairs(_G.ZenXAHMADConfig) do
            if type(v) == "boolean" then
                f:write(string.format("[%q]=%s,\n", k, tostring(v)))
            elseif type(v) == "number" then
                f:write(string.format("[%q]=%s,\n", k, tostring(v)))
            elseif type(v) == "string" then
                f:write(string.format("[%q]=%q,\n", k, v))
            end
        end
        f:write("},\n")
        f:write("CustomTextData = {\n")
        local data = _G.ZenXAHMAD and _G.ZenXAHMAD.CustomTextData
        if data then
            for k, v in pairs(data) do
                if type(v) == "boolean" then
                    f:write(string.format("[%q]=%s,\n", k, tostring(v)))
                elseif type(v) == "number" then
                    f:write(string.format("[%q]=%s,\n", k, tostring(v)))
                elseif type(v) == "string" then
                    f:write(string.format("[%q]=%q,\n", k, v))
                end
            end
        end
        f:write("},\n")
        f:write("}\n")
        f:close()
    end)
end

local function LoadZenXAHMADConfig()
    pcall(function()
        local f = io.open(CONFIG_FILE, "r")
        if not f then return end
        local data = f:read("*a")
        f:close()
        local chunk = load(data)
        if not chunk then return end
        local saved = chunk()
        if type(saved) ~= "table" then return end
        if type(saved.ZenXAHMADConfig) == "table" then
            for k, v in pairs(saved.ZenXAHMADConfig) do
                _G.ZenXAHMADConfig[k] = v
            end
        end
        if type(saved.CustomTextData) == "table" then
            _G.ZenXAHMAD = _G.ZenXAHMAD or {}
            _G.ZenXAHMAD.CustomTextData =
                _G.ZenXAHMAD.CustomTextData or {}
            for k, v in pairs(saved.CustomTextData) do
                _G.ZenXAHMAD.CustomTextData[k] = v
            end
        end
    end)
end

LoadZenXAHMADConfig()

-- ==============================================================================
-- ================= DATA & LOGIC MOD SKIN ======================================
-- ==============================================================================
_G.VIP_Attachments = {
    [1101004236]={1010042307,1010042306,1010042308,1010042304,1010042300,1010042305,1010042299,1010042298,1010042297,1010042296,1010042295,1010042294,0,1010042314,1010042309,1010042316,1010042317,1010042318,1010042310,1010042315,1010042319,0},
    [1101001116]={1010011106,1010011107,1010011108,0,1010011109,1010011112,1010011105,1010011104,1010011103,0,1010011102,0,0,0,0,0,0,0,0,0,0,0},
    [1101001128]={1010011232,1010011233,1010011234,1010011228,1010011227,1010011229,1010011226,1010011225,1010011224,1010011223,1010011222,0,0,0,0,0,0,0,0,0,0,0},
    [1101001154]={1010011487,1010011488,1010011489,1010011493,1010011490,1010011494,1010011486,1010011485,1010011484,1010011483,1010011482,1010011497,0,0,0,0,0,0,0,0,1010011498,0},
    [1101001174]={1010011667,1010011668,1010011669,1010011673,1010011670,1010011674,1010011666,1010011665,1010011664,1010011663,1010011662,0,0,0,0,0,0,0,0,0,0,0},
    [1101001213]={1010012067,1010012068,1010012069,1010012072,1010012070,1010012073,1010012066,1010012065,1010012064,1010012063,1010012062,0,0,0,0,0,0,0,0,0,1010012074,0},
    [1101001231]={1010012267,1010012268,1010012269,1010012273,1010012272,1010012274,1010012266,1010012265,1010012264,1010012263,1010012262,1010012075,0,0,0,0,0,0,0,0,1010012275,0},
    [1101001242]={1010012357,1010012358,1010012359,1010012363,1010012362,1010012364,1010012356,1010012355,1010012354,1010012353,1010012352,1010012276,0,0,0,0,0,0,0,0,1010012365,0},
    [1101001249]={1010012437,1010012438,1010012439,1010012443,1010012442,1010012444,1010012436,1010012435,1010012434,1010012433,1010012432,1010012366,0,0,0,0,0,0,0,0,1010012445,0},
    [1101001256]={1010012588,1010012589,1010012590,1010012593,1010012592,1010012594,1010012587,1010012586,1010012585,1010012584,1010012583,1010012582,0,0,0,0,0,0,0,0,1010012595,0},
    [1101001265]={1010012698,1010012699,1010012700,1010012703,1010012702,1010012704,1010012697,1010012696,1010012695,1010012694,1010012693,1010012692,0,0,0,0,0,0,0,0,1010012705,0},
    [1101001276]={1010012698,1010012699,1010012700,1010012703,1010012702,1010012704,1010012697,1010012696,1010012695,1010012694,1010012693,1010012692,0,0,0,0,0,0,0,0,1010012705,0},
    [1101002029]={1010020249,1010020250,1010020255,1010020247,1010020246,1010020248,1010020240,1010020239,1010020238,1010020237,1010020236,1010020235,0,0,0,0,0,0,0,1010020257,1010020256,1010020258},
    [1101002056]={1010020519,0,0,1010020517,1010020516,1010020518,1010020500,1010020509,1010020508,1010020507,1010020506,1010020505,0,0,0,0,0,0,0,0,0,0},
    [1101002081]={1010020768,1010020769,1010020770,1010020766,1010020760,1010020767,1010020759,1010020758,1010020757,1010020756,1010020755,1010020776,0,0,0,0,0,0,0,1010020775,1010020777,1010020778},
    [1101003070]={1010030654,1010030653,1010030655,1010030649,1010030648,1010030650,1010030647,1010030646,1010030645,1010030644,1010030643,1010030642,0,1010030658,1010030656,1010030660,1010030662,1010030659,1010030657,0,1010030663,0},
    [1101003080]={1010030754,1010030753,1010030755,1010030749,1010030748,1010030750,1010030747,1010030746,1010030745,1010030744,1010030743,1010030742,0,1010030758,1010030756,1010030760,1010030762,1010030759,1010030757,0,1010030763,0},
    [1101003099]={1010030943,1010030944,1010030945,1010030939,1010030938,1010030942,1010030937,1010030936,1010030935,1010030934,1010030933,1010030932,0,1010030947,1010030946,1010030948,1010030949,1010030953,1010030952,0,1010030955,0},
    [1101003119]={1010031139,1010031140,1010031142,1010031138,1010031137,1010031146,1010031136,1010031135,1010031134,1010031133,1010031132,0,0,1010031144,1010031143,0,0,0,1010031145,0,0,0},
    [1101003146]={1010031229,1010031230,1010031237,1010031228,1010031227,1010031242,1010031226,1010031225,1010031224,1010031223,1010031222,0,0,1010031239,1010031238,0,0,0,1010031240,0,0,0},
    [1101003167]={1010031609,1010031610,1010031613,1010031608,1010031607,1010031617,1010031606,1010031605,1010031604,1010031603,1010031602,1010031618,0,1010031615,1010031614,1010031620,1010031622,1010031619,1010031616,0,1010031623,0},
    [1101003181]={1010031765,1010031764,1010031766,1010031759,1010031758,1010031763,1010031757,1010031756,1010031755,1010031754,1010031753,1010031752,0,1010031769,1010031767,1010031773,1010031774,1010031772,1010031768,0,1010031775,0},
    [1101003195]={1010031912,1010031911,1010031913,1010031908,1010031907,1010031909,1010031906,1010031905,1010031904,1010031903,1010031902,1010031901,0,1010031916,1010031914,1010031918,1010031919,1010031917,1010031915,0,1010031921,0},
    [1101003208]={1010032034,1010032033,1010032045,1010032029,1010032028,1010032032,1010032027,1010032026,1010032025,1010032024,1010032023,1010032022,0,1010032038,1010032036,1010032042,1010032043,1010032039,1010032037,0,1010032044,0},
    [1101004046]={1010040474,1010040475,1010040476,1010040472,1010040471,1010040473,1010040470,1010040469,1010040468,1010040467,1010040466,1010040481,0,1010040479,1010040477,1010040482,1010040483,1010040484,1010040478,1010040480,1010040485,0},
    [1101004062]={1010040578,1010040577,1010040579,1010040575,1010040570,1010040576,1010040569,1010040568,1010040567,1010040566,1010040565,1010040564,0,1010040585,1010040580,1010040587,1010040588,1010040589,1010040584,1010040586,1010040590,1010040594},
    [1101004098]={1010040924,1010040926,1010040925,0,1010040937,1010040938,1010040935,1010040934,1010040929,1010040928,1010040927,0,0,1010040939,1010040945,0,0,0,1010040944,1010040936,0,0},
    [1101004138]={1010041136,1010041137,1010041138,1010041134,1010041129,1010041135,1010041128,1010041127,1010041126,1010041125,1010041124,0,0,1010041145,1010041139,0,0,0,1010041144,1010041146,0,0},
    [1101004163]={1010041570,1010041574,1010041575,1010041568,1010041567,1010041569,1010041566,1010041565,1010041564,1010041560,1010041554,0,0,1010041578,1010041576,0,0,0,1010041577,1010041579,0,0},
    [1101004201]={1010041956,1010041957,1010041958,1010041950,1010041949,1010041955,1010041948,1010041947,1010041946,1010041945,1010041944,1010041967,0,1010041965,1010041959,0,0,0,1010041960,1010041966,0,0},
    [1101004209]={1010042038,1010042037,1010042039,1010042035,1010042034,1010042036,1010042029,1010042028,1010042027,1010042026,1010042025,1010042024,0,1010042046,1010042044,1010042048,1010042049,1010042054,1010042045,1010042047,1010042055,0},
    [1101004218]={1010042128,1010042127,1010042129,1010042125,1010042124,1010042126,1010042119,1010042118,1010042117,1010042116,1010042115,1010042114,0,1010042136,1010042134,1010042138,1010042139,1010042144,1010042135,1010042137,1010042145,0},
    [1101004226]={1010042238,1010042237,1010042239,1010042235,1010042234,1010042236,1010042233,1010042232,1010042231,1010042219,1010042218,1010042217,0,1010042243,1010042241,1010042245,1010042246,1010042247,1010042242,1010042244,1010042248,0},
    [1101004246]={1010042406,1010042407,1010042408,1010042404,1010042400,1010042405,1010042399,1010042398,1010042397,1010042396,1010042395,1010042394,0,1010042414,1010042409,1010042416,1010042417,1010042418,1010042410,1010042415,1010042419,1010042420},
    [1101005038]={0,0,1010050327,1010050329,1010050328,1010050330,1010050326,1010050325,1010050324,1010050323,1010050322,1010050334,0,0,0,0,0,0,0,0,0,0},
    [1101005052]={0,0,1010050467,1010050469,1010050468,1010050470,1010050466,1010050465,1010050464,1010050463,1010050462,1010050473,0,0,0,0,0,0,0,0,0,0},
    [1101005098]={0,0,1010050928,1010050930,1010050929,1010050932,1010050927,1010050926,1010050925,1010050924,1010050923,1010050922,0,0,0,0,0,0,0,0,0,0},
    [1101006062]={1010060573,1010060572,1010060574,1010060564,1010060563,1010060571,1010060562,1010060561,1010060554,1010060553,1010060552,1010060551,0,1010060583,1010060581,1010060591,1010060592,1010060584,1010060582,0,1010060593,0},
    [1101006075]={1010060702,1010060701,1010060703,1010060698,1010060697,1010060699,1010060696,1010060695,1010060694,1010060693,1010060692,1010060691,0,1010060706,1010060704,1010060708,1010060709,1010060707,1010060705,0,1010060711,0},
    [1101006085]={1010060796,1010060795,1010060797,1010060793,1010060789,1010060794,1010060788,1010060787,1010060786,1010060785,1010060784,1010060783,0,1010060800,1010060798,1010060804,1010060805,1010060803,1010060799,0,1010060806,0},
    [1101007046]={1010070410,1010070413,1010070414,1010070408,1010070407,1010070409,1010070406,1010070405,1010070404,1010070403,1010070402,1010070418,0,1010070417,1010070415,1010070420,1010070422,1010070419,1010070416,0,1010070423,0},
    [1101007062]={1010070579,1010070578,1010070581,1010070576,1010070575,1010070577,1010070574,1010070573,1010070572,1010070571,1010070569,1010070568,0,1010070584,1010070582,1010070585,1010070586,1010070587,1010070583,0,1010070588,0},
    [1101007071]={1010070663,1010070662,1010070664,1010070659,1010070658,1010070660,1010070657,1010070656,1010070655,1010070654,1010070653,1010070652,0,1010070667,1010070665,1010070668,1010070669,1010070670,1010070666,0,1010070672,0},
    [1101008051]={1010080463,1010080464,1010080465,1010080459,1010080458,1010080462,1010080457,1010080456,1010080455,1010080454,1010080453,1010080452,0,1010080467,1010080466,1010080468,1010080469,1010080473,1010080472,0,1010080475,0},
    [1101008061]={1010080563,1010080564,1010080565,1010080559,1010080558,1010080562,1010080557,1010080556,1010080555,1010080554,1010080553,0,0,1010080567,1010080566,0,0,0,1010080572,0,0,0},
    [1101008070]={1010080609,1010080612,1010080613,1010080608,1010080607,1010080617,1010080606,1010080605,1010080604,1010080603,1010080602,0,0,1010080615,1010080614,0,0,0,1010080616,0,0,0},
    [1101008081]={1010080740,1010080743,1010080745,1010080738,1010080737,1010080739,1010080736,1010080735,1010080734,1010080733,1010080732,1010080748,0,1010080747,1010080746,1010080750,1010080752,1010080749,1010080744,0,1010080753,0},
    [1101008104]={1010080980,1010080982,1010080984,1010080978,1010080977,1010080979,1010080976,1010080975,1010080974,1010080973,1010080972,1010080992,0,1010080986,1010080985,1010080989,1010080987,1010080993,1010080983,0,1010080988,0},
    [1101008116]={1010081110,1010081112,1010081114,1010081108,1010081107,1010081109,1010081106,1010081105,1010081104,1010081103,1010081102,0,0,1010081116,1010081115,0,0,0,1010081113,0,0,0},
    [1101008126]={1010081210,1010081225,1010081226,1010081208,1010081207,1010081209,1010081206,1010081205,1010081204,1010081203,1010081202,1010081218,0,1010081217,1010081216,1010081219,1010081220,1010081222,1010081214,1010081228,1010081227,1010081229},
    [1101008136]={1010081314,1010081315,1010081316,1010081312,1010081308,1010081313,1010081307,1010081306,1010081305,1010081304,1010081303,1010081302,0,1010081318,1010081317,1010081322,1010081323,1010081325,1010081324,0,1010081326,0},
    [1101008146]={1010081401,1010081402,1010081403,1010081398,1010081397,1010081399,1010081396,1010081395,1010081394,1010081393,1010081392,1010081391,0,1010081405,1010081404,1010081406,1010081407,1010081409,1010081408,0,1010081411,0},
    [1101008154]={1010081531,1010081532,1010081533,1010081528,1010081527,1010081529,1010081526,1010081525,1010081524,1010081523,1010081522,1010081521,0,1010081541,1010081534,1010081542,1010081543,1010081545,1010081544,0,1010081546,0},
    [1101008163]={1010081582,1010081583,1010081584,1010081579,1010081578,1010081580,1010081577,1010081576,1010081575,1010081574,1010081573,1010081572,0,1010081586,1010081585,1010081587,1010081588,1010081590,1010081589,0,1010081592,0},
    [1101012033]={1010120284,1010120285,1010120286,1010120280,1010120279,1010120283,1010120278,1010120277,1010120276,1010120275,1010120274,1010120273,0,0,0,0,0,0,0,0,1010120287,0},
    [1101100012]={1011000066,1011000067,1011000068,0,0,0,1011000058,1011000057,1011000056,1011000055,1011000054,1011000053,0,0,0,0,0,0,0,0,1011000073,0},
    [1101102007]={1011010025,1011010024,1011010026,1011010020,1011010019,1011010023,1011010018,1011010017,1011010016,1011010015,1011010014,1011010013,0,0,0,0,0,0,0,0,1011010027,0},
    [1101102017]={1011020027,1011020028,1011020029,1011020025,1011020024,1011020026,1011020019,1011020018,1011020017,1011020016,1011020015,1011020014,0,1011020036,1011020034,1011020038,1011020039,1011020044,1011020035,1011020037,1011020045,1011020047},
    [1101102025]={1011020127,1011020128,1011020129,1011020125,1011020124,1011020126,1011020119,1011020118,1011020117,1011020116,1011020115,1011020114,0,1011020136,1011020134,1011020138,1011020139,1011020144,1011020135,1011020137,1011020145,0},
    [1101102041]={1011020214,1011020215,1011020216,1011020212,1011020211,1011020213,1011020209,1011020208,1011020207,1011020206,1011020205,1011020204,0,1011020219,1011020217,1011020222,1011020223,1011020224,1011020218,1011020221,1011020225,1011020229},
    [1101102049]={1011020356,1011020357,1011020358,1011020354,1011020350,1011020355,1011020349,1011020348,1011020347,1011020346,1011020345,1011020344,0,1011020364,1011020359,1011020366,1011020367,1011020368,1011020360,1011020365,1011020369,1011020370},
    [1101101007]={1011020436,1011020437,1011020438,1011020434,1011020430,1011020435,1011020429,1011020428,1011020427,1011020426,1011020425,1011020424,0,1011020444,1011020439,1011020446,1011020447,1011020448,1011020440,1011020445,1011020449,1011020450},
    [1102001120]={1020011137,1020011138,1020011139,1020011135,1020011134,1020011136,1020011133,1020011132,0,0,0,0,0,0,0,0,0,0,0,1020011142,0,0},
    [1102001130]={1020011247,1020011248,1020011249,1020011245,1020011244,1020011246,1020011243,1020011242,0,0,0,0,0,0,0,0,0,0,0,1020011250,0,0},
    [1102002043]={1020020372,1020020374,1020020373,1020020383,1020020380,1020020384,1020020379,1020020378,1020020377,1020020376,1020020375,1020020388,0,1020020385,1020020387,0,0,0,1020020386,0,0,0},
    [1102002061]={1020020552,1020020554,1020020553,1020020563,1020020562,1020020564,1020020559,1020020558,1020020557,1020020556,1020020555,1020020578,0,1020020565,1020020567,1020020573,1020020574,1020020572,1020020566,0,1020020569,0},
    [1102002136]={1020021314,1020021313,1020021315,1020021309,1020021308,1020021312,1020021307,1020021306,1020021305,1020021304,1020021303,1020021302,0,1020021318,1020021316,1020021323,1020021324,1020021322,1020021317,0,1020021325,0},
    [1102002424]={1020024193,1020024192,1020024194,1020024189,1020024188,1020024190,1020024187,1020024186,1020024185,1020024184,1020024183,1020024182,0,1020024197,1020024195,1020024199,1020024200,1020024198,1020024196,0,1020024202,0},
    [1102003080]={1020030755,1020030756,1020030758,0,1020030749,1020030754,1020030748,1020030747,1020030746,1020030745,1020030744,1020030764,0,1020030760,0,1020030759,1020030757,0,0,1020030765,0,0},
    [1102003100]={1020030956,1020030957,1020030958,1020030954,1020030950,1020030955,1020030949,1020030948,1020030947,1020030946,1020030945,1020030944,0,1020030964,0,1020030960,1020030959,1020030965,0,1020030967,1020030966,1020030968},
    [1102005064]={1020050588,1020050589,1020050590,0,0,0,1020050587,1020050586,1020050585,1020050584,1020050583,1020050582,0,0,0,0,0,0,0,0,1020050592,0},
    [1103001101]={1030010954,1030010955,1030010956,0,0,0,0,0,0,0,1030010953,1030010952,1030010951,0,0,0,0,0,0,1030010957,0,1030010958},
    [1103001146]={1030011344,1030011345,1030011346,0,0,0,0,0,0,0,1030011343,1030011342,1030011341,0,0,0,0,0,0,1030011347,0,1030011348},
    [1103001154]={1030011484,1030011485,1030011486,0,0,0,0,0,0,0,1030011483,1030011482,1030011481,0,0,0,0,0,0,1030011487,0,1030011488},
    [1103001179]={1030011738,1030011739,1030011741,0,0,0,1030011737,1030011736,1030011735,1030011734,1030011733,1030011732,1030011731,0,0,0,0,0,0,1030011742,1030011743,1030011744},
    [1103001191]={1030011858,1030011859,1030011861,0,0,0,1030011857,1030011856,1030011855,1030011854,1030011853,1030011852,1030011851,0,0,0,0,0,0,1030011862,1030011863,1030011864},
    [1103001202]={1030011948,1030011949,1030011950,0,0,0,1030011947,1030011946,1030011945,1030011944,1030011943,1030011942,1030011941,0,0,0,0,0,0,1030011951,1030011952,1030011953},
    [1103002030]={1030020245,1030020246,1030020247,1030020252,1030020249,1030020253,1030020258,1030020257,1030020256,1030020255,1030020244,1030020243,1030020242,0,0,0,0,0,0,1030020248,0,0},
    [1103002059]={1030020544,1030020545,1030020546,1030020542,1030020539,1030020543,1030020538,1030020537,1030020536,1030020535,1030020534,1030020533,1030020532,0,0,0,0,0,0,1030020547,1030020548,0},
    [1103002087]={1030020824,1030020825,1030020826,0,0,0,1030020818,1030020817,1030020816,1030020815,1030020814,1030020813,1030020812,0,0,0,0,0,0,1030020827,1030020828,0},
    [1103002106]={1030021009,1030021010,1030021012,1030021015,1030021014,1030021016,1030021008,1030021007,1030021006,1030021005,1030021004,1030021003,1030021002,0,0,0,0,0,0,1030021013,1030021017,0},
    [1103002113]={1030021079,1030021080,1030021082,1030021085,1030021084,1030021086,1030021078,1030021077,1030021076,1030021075,1030021074,1030021073,1030021072,0,0,0,0,0,0,1030021083,1030021087,0},
    [1103003022]={1030030165,1030030166,1030030167,1030030172,1030030169,1030030173,0,0,0,0,1030030164,1030030163,1030030162,0,0,0,0,0,0,0,0,0},
    [1103003030]={1030030256,1030030257,1030030258,1030030254,1030030253,1030030255,1030030248,1030030247,1030030246,1030030245,1030030244,1030030243,1030030242,0,0,0,0,0,0,1030030259,1030030249,0},
    [1103003042]={1030030374,1030030375,1030030376,1030030372,1030030369,1030030373,0,0,0,0,1030030364,1030030363,1030030362,0,0,0,0,0,0,1030030377,0,0},
    [1103003051]={1030030458,1030030459,1030030460,1030030456,1030030455,1030030457,0,0,0,0,1030030454,1030030453,1030030452,0,0,0,0,0,0,1030030463,0,0},
    [1103003062]={1030030568,1030030569,1030030570,1030030566,1030030565,1030030567,0,0,0,0,1030030564,1030030563,1030030562,0,0,0,0,0,0,1030030572,0,0},
    [1103003079]={1030030744,1030030745,1030030746,1030030742,1030030740,1030030743,1030030738,1030030737,1030030736,1030030735,1030030734,1030030733,1030030732,0,0,0,0,0,0,1030030747,1030030739,0},
    [1103003087]={1030030825,1030030826,1030030827,1030030823,1030030824,1030030824,1030030818,1030030817,1030030816,1030030815,1030030814,1030030813,1030030812,0,0,0,0,0,0,1030030828,1030030819,0},
    [1103004037]={1030040315,1030040316,1030040317,1030040325,1030040324,1030040323,0,0,0,0,1030040314,1030040313,1030040312,1030040327,1030040326,0,0,0,1030040328,1030040329,0,0},
    [1103006030]={1030060245,1030060246,1030060247,0,1030060253,1030060252,0,0,0,0,1030060244,1030060243,1030060242,0,0,0,0,0,0,0,0,0},
    [1103007028]={1030070233,1030070234,1030070235,1030070226,1030070225,1030070227,1030070218,1030070217,1030070216,1030070215,1030070214,1030070213,1030070212,0,0,0,0,0,0,1030070236,1030070219,0},
    [1103012010]={0,0,0,0,0,0,1030120038,1030120037,1030120036,1030120035,1030120034,1030120033,1030120032,0,0,0,0,0,0,0,0,0},
    [1103012019]={0,0,0,0,0,0,1030120138,1030120137,1030120136,1030120135,1030120134,1030120133,1030120132,0,0,0,0,0,0,0,0,0},
    [1103012031]={0,0,0,0,0,0,1030120258,1030120257,1030120256,1030120255,1030120254,1030120253,1030120252,0,0,0,0,0,0,0,0,0},
    [1103012039]={0,0,0,0,0,0,1030120339,1030120338,1030120337,1030120336,1030120335,1030120334,1030120333,0,0,0,0,0,0,0,0,0},
    [1103102007]={1031020026,1031020027,1031020028,1031020024,1031020023,1031020025,1031020019,1031020018,1031020017,1031020016,1031020015,1031020014,1031020013,0,0,0,0,0,0,1031020029,0,0},
    [1105001034]={0,0,0,0,1050010287,1050010289,1050010286,1050010285,1050010284,1050010283,1050010282,0,0,0,0,0,0,0,0,1050010292,0,0},
    [1105001048]={0,0,0,1050010429,1050010428,1050010434,1050010427,1050010426,1050010425,1050010424,1050010423,0,0,0,0,0,0,0,0,1050010435,0,1050010436},
    [1105001069]={0,0,0,1050010639,1050010638,1050010640,1050010637,1050010636,1050010635,1050010634,1050010633,1050010645,0,0,0,0,0,0,0,1050010643,1050010646,1050010644},
    [1105002091]={0,0,0,0,0,0,1050020847,1050020846,1050020845,1050020844,1050020843,1050020842,0,0,0,0,0,0,0,0,0,1050020848},
    [1105010019]={0,0,0,0,0,0,1050100144,1050100143,1050100142,1050100141,1050100139,1050100138,0,0,0,0,0,0,0,0,0,0}
}

_G.BaseAttachToIndex = {
    [201010]=1, [201005]=1, [201004]=1, [201009]=2, [201003]=2, [201002]=2, 
    [201011]=3, [201007]=3, [201006]=3, [204012]=4, [204005]=4, [204008]=4, 
    [204011]=5, [204004]=5, [204007]=5, [204013]=6, [204006]=6, [204009]=6, 
    [203001]=7, [203002]=8, [203003]=9, [203014]=10, [203004]=11, [203015]=12, [203005]=13, 
    [202002]=14, [202001]=15, [202004]=16, [202005]=17, [202007]=18, [202006]=19, 
    [205002]=20, [205003]=20, [205001]=20, [203018]=21, [204014]=22 
}

_G.VipAttachToIndex = {}
for skinId, attachList in pairs(_G.VIP_Attachments) do
    for index, attachId in ipairs(attachList) do
        if attachId > 0 then
            _G.VipAttachToIndex[attachId] = index
        end
    end
end

_G.WeaponSkinMap = _G.WeaponSkinMap or {}
_G.VehicleSkinMap = _G.VehicleSkinMap or {}
_G.OutfitMap = _G.OutfitMap or {}
_G.skinIdCache = _G.skinIdCache or {}
_G.skinIdCache2 = _G.skinIdCache2 or {}

_G.OutfitSkins = {
    Suit = {403003,1407916,1406469,1405870,1407140,1407141,1407142,1407550,1406638,1406872,1406971,1407103,1407512,1407391,1407366,1407330,1407329,1407286,1407285,1407277,1407276,1407275,1407225,1407224,1407259,1407161,1407160,1407107,1407106,1407079,1407048,1406977,1406976,1406898,1400569,1404000,1404049,1400119,1400117,1406060,1406891,1400687,1405160,1405145,1405436,1405435,1405434,1405064,1405207,1406895,1400333,1400377,1405092,1405121,1406889,1407278,1407279,1407381,1407380,1407385,1406389,1406388,1406387,1406386,1406385,1406140,1400782,1407392,1407318,1407317,1407404,1407402,1407401,1407387,1404434,1404437,1404440,1404448,1400324,1400708,1404043,1404048,1405953,1400101,1404153,1407440,1407441},
    Bag = {
        {501001, 501002, 501003}, {1501001174, 1501002174, 1501003174}, {1501001220, 1501002220, 1501003220},
        {1501001051, 1501002051, 1501003051}, {1501001443, 1501002443, 1501003443}, {1501001265, 1501002265, 1501003265},
        {1501001321, 1501002321, 1501003321}, {1501001277, 1501002277, 1501003277}, {1501001550, 1501002550, 1501003550},
        {1501001592, 1501002592, 1501003592}, {1501001608, 1501002608, 1501003608}, {1501001024, 1501002024, 1501003024},
        {1501001019, 1501002019, 1501003019}, {1501001179, 1501002179, 1501003179}, {1501001194, 1501002194, 1501003194},
        {1501001346, 1501002346, 1501003346}
    },
    Helmet = {
        {502001, 502002, 502003}, {1502001014, 1502002014, 1502003014}, {1502001349, 1502002349, 1502003349},
        {1502001012, 1502002012, 1502003012}, {1502001009, 1502002009, 1502003009}, {1502001397, 1502002397, 1502003397},
        {1502001390, 1502002390, 1502003390}, {1502001381, 1502002381, 1502003381}, {1502001358, 1502002358, 1502003358},
        {1502001350, 1502002350, 1502003350}, {1502001342, 1502002342, 1502003342}
    },
    Pet = {50000,50001,50002,50003,50004,50005,50006,50021,50022,50038,50039,50040}
}

_G.skinIdMappings = {
    [101004]={101004,1101004046,1101004246,1101004226,1101004236,1101004062,1101004078,1101004086,1101004201,1101004218},
    [101001]={101001,1101001276,1101001089,1101001213,1101001172,1101001127,1101001230,1101001241},                    
    [101003]={101003,1101003227,1103003208,1101003195,1101003187,1101003098,1101003166,1101003218},                    
    [102002]={102002,1102002136,1102002043,1102002061,1102002424},                                          
    [101008]={101008,1101008146,1101008154,1101008079,1101008126,1101008104,1101008146,1101008061,1101008116},                    
    [101006]={101006,1101006085,1101006061,1101006074,1101006043,1101006032,1101006084},
    [102001]={102001, 1102001120},
    [101005]={101005, 1101005098},
    [104003]={104003, 1104003037},
    [104004]={104004, 1104004035, 1104004041}
}

_G.VehicleSkins = { 
    [1961001] = { 1961007, 1961010, 1961012, 1961013, 1961014, 1961015, 1961016, 1961017, 1961018, 1961020, 1961021, 1961024, 1961025, 1961029, 1961030, 1961031, 1961032, 1961033, 1961034, 1961035, 1961036, 1961037, 1961038, 1961039, 1961040, 1961041, 1961042, 1961043, 1961044, 1961045, 1961046, 1961047, 1961048, 1961049, 1961050, 1961051, 1961052, 1961053, 1961054, 1961055, 1961056, 1961057, 1961058, 1961059, 1961060, 1961061, 1961062, 1961063, 1961064, 1961065, 1961066, 1961067, 1961068, 1961069, 1961136, 1961137, 1961138, 1961139, 1961140, 1961141, 1961142, 1961143, 1961144, 1961145, 1961147, 1961148, 1961149, 1961150, 1961151, 1961152, 1961153 },
    [1903001] = { 1903005, 1903006, 1903007, 1903008, 1903011, 1903012, 1903013, 1903014, 1903015, 1903016, 1903017, 1903018, 1903019, 1903020, 1903021, 1903022, 1903023, 1903024, 1903029, 1903030, 1903031, 1903032, 1903033, 1903034, 1903035, 1903036, 1903037, 1903039, 1903040, 1903041, 1903042, 1903043, 1903044, 1903045, 1903046, 1903051, 1903052, 1903053, 1903054, 1903055, 1903056, 1903057, 1903058, 1903059, 1903060, 1903061, 1903062, 1903063, 1903066, 1903067, 1903068, 1903069, 1903070, 1903071, 1903072, 1903073, 1903074, 1903075, 1903076, 1903079, 1903080, 1903081, 1903082, 1903084, 1903085, 1903086, 1903087, 1903088, 1903089, 1903090, 1903189, 1903190, 1903191, 1903192, 1903193, 1903194, 1903195, 1903196, 1903197, 1903198, 1903199, 1903200, 1903201, 1903202, 1903203, 1903204, 1903205, 1903206, 1903207, 1903208, 1903209, 1903210, 1903211, 1903212, 1903213, 1903214, 1903215, 1903216, 1903217, 1903218, 1903219, 1903220, 1903221, 1903222, 1903223, 1903225, 1903226, 1903227, 1903228 }, 
    [1915001] = { 1915002, 1915003, 1915004, 1915005, 1915006, 1915007, 1915008, 1915009, 1915010, 1915011, 1915012, 1915013, 1915014, 1915015, 1915016, 1915017, 1915018, 1915019, 1915020, 1915021, 1915022, 1915023, 1915024, 1915025, 1915026, 1915027, 1915099 },          
    [1908001] = { 1908002, 1908003, 1908005, 1908006, 1908007, 1908008, 1908009, 1908010, 1908011, 1908012, 1908013, 1908015, 1908016, 1908017, 1908018, 1908019, 1908021, 1908023, 1908030, 1908031, 1908032, 1908033, 1908034, 1908035, 1908036, 1908037, 1908039, 1908040, 1908041, 1908043, 1908047, 1908049, 1908050, 1908051, 1908052, 1908053, 1908054, 1908055, 1908056, 1908057, 1908059, 1908060, 1908061, 1908062, 1908063, 1908064, 1908066, 1908067, 1908068, 1908069, 1908070, 1908075, 1908076, 1908077, 1908078, 1908080, 1908081, 1908082, 1908083, 1908084, 1908085, 1908086, 1908087, 1908088, 1908089, 1908091, 1908094, 1908095, 1908096, 1908097, 1908098, 1908099, 1908100, 1908101, 1908102, 1908104, 1908105, 1908106, 1908107, 1908108, 1908109, 1908110, 1908111, 1908112, 1908188, 1908189 },   
    [1907001] = { 1907007, 1907008, 1907010, 1907011, 1907012, 1907013, 1907014, 1907016, 1907018, 1907019, 1907021, 1907022, 1907023, 1907025, 1907026, 1907027, 1907028, 1907029, 1907030, 1907032, 1907033, 1907034, 1907035, 1907036, 1907037, 1907038, 1907040, 1907041, 1907043, 1907044, 1907045, 1907046, 1907047, 1907048, 1907049, 1907050, 1907051, 1907052, 1907053, 1907054, 1907055, 1907056, 1907058, 1907059, 1907060, 1907061, 1907062, 1907063, 1907064, 1907065, 1907066, 1907067, 1907068, 1907069, 1907070, 1907071, 1907072, 1907073, 1907074 }
}
_G.CustSlotType = { ClothesEquipemtSlot=5, BackpackEquipemtSlot=8, HelmetEquipemtSlot=9, ParachuteEquipemtSlot=11, GlideEquipemtSlot=15 }

local function DownloadGameItem(id)
    local puffer_manager = require('client.slua.logic.download.puffer.puffer_manager')
    local puffer_const = require('client.slua.logic.download.puffer_const')
    if puffer_manager and puffer_const and puffer_manager.GetState(puffer_const.ENUM_DownloadType.ODPTD, {id}) ~= puffer_const.ENUM_DownloadState.Done then
        puffer_manager.Download(puffer_const.ENUM_DownloadType.ODPTD, {id})
    end
end
_G.download_item = DownloadGameItem

_G.get_skin_id = function(weaponID)
    if not weaponID then return nil end
    local targetSkinId = _G.WeaponSkinMap and _G.WeaponSkinMap[weaponID]
    if targetSkinId and targetSkinId > 0 then
        if not _G.skinIdCache2[targetSkinId] then
            if _G.download_item then pcall(_G.download_item, targetSkinId) end
            _G.skinIdCache2[targetSkinId] = true
        end
        return targetSkinId
    end
    return weaponID
end

_G.equip_character_avatar = function(Character)
    if not Character or not slua.isValid(Character) or not Character.AvatarComponent2 then return end
    local BackpackUtils = import("BackpackUtils")
    local SlotSyncData = Character.AvatarComponent2.NetAvatarData and Character.AvatarComponent2.NetAvatarData.SlotSyncData
    if not SlotSyncData or not slua.isValid(SlotSyncData) or not BackpackUtils then return end
    
    local function EquipAvatar(ApplyDataIdx, mappedSkin, ApplyEquipSlot, isLevelDependent, levelFunc)
        if not mappedSkin or mappedSkin == 0 then return end
        local slotData = SlotSyncData:Get(ApplyDataIdx)
        if slotData and slotData.SlotID == ApplyEquipSlot then
            local applyItemId = mappedSkin
            if isLevelDependent and type(mappedSkin) == "table" then
                local level = levelFunc(slotData.AdditionalItemID) or 1
                if level < 1 then level = 1 end
                if level > 3 then level = 3 end
                applyItemId = mappedSkin[level] or mappedSkin[1]
            end

            if not applyItemId or applyItemId == 0 or slotData.ItemId == applyItemId then return end

            if not _G.skinIdCache[applyItemId] then
                if _G.download_item then pcall(_G.download_item, applyItemId) end
                _G.skinIdCache[applyItemId] = true
            end

            slotData.ItemId = applyItemId
            SlotSyncData:Set(ApplyDataIdx, slotData)
            Character.AvatarComponent2:OnRep_BodySlotStateChanged()
        end
    end

    local hasGliderSlot = false
    for i = 0, SlotSyncData:Num() - 1 do
        local slotData = SlotSyncData:Get(i)
        if slotData and slotData.SlotID == _G.CustSlotType.GlideEquipemtSlot then 
            hasGliderSlot = true
            break 
        end
    end
    if not hasGliderSlot then SlotSyncData:Add({ SlotID = _G.CustSlotType.GlideEquipemtSlot, ItemId = 0 }) end

    for i = 0, SlotSyncData:Num() - 1 do
        EquipAvatar(i, _G.OutfitMap.Suit or 0, _G.CustSlotType.ClothesEquipemtSlot, false)
        EquipAvatar(i, _G.OutfitMap.Bag, _G.CustSlotType.BackpackEquipemtSlot, true, BackpackUtils.GetEquipmentBagLevel)
        EquipAvatar(i, _G.OutfitMap.Helmet, _G.CustSlotType.HelmetEquipemtSlot, true, BackpackUtils.GetEquipmentHelmetLevel)
        EquipAvatar(i, _G.OutfitMap.Parachute or 0, _G.CustSlotType.ParachuteEquipemtSlot, false)
    end
end

_G.ApplyWeaponSkins = function(PlayerCharacter)
    pcall(function()
        local WeaponManager = PlayerCharacter:GetWeaponManager()
        if not slua.isValid(WeaponManager) then return end
        
        for slot = 1, 3 do
            local Weapon = WeaponManager:GetInventoryWeaponByPropSlot(slot)
            if slua.isValid(Weapon) and slua.isValid(Weapon.synData) then
                local WeaponID = Weapon:GetWeaponID()
                local SkinID = _G.get_skin_id(WeaponID) or WeaponID
                local isModified = false
                
                local SkinData = Weapon.synData:Get(7) 
                if SkinData and SkinData.defineID and SkinData.defineID.TypeSpecificID ~= SkinID then
                    SkinData.defineID.TypeSpecificID = SkinID
                    Weapon.synData:Set(7, SkinData)
                    if Weapon.SetWeaponAvatarID then pcall(function() Weapon:SetWeaponAvatarID(SkinID) end) end
                    if not _G.skinIdCache[SkinID] then 
                        _G.download_item(SkinID)
                        _G.skinIdCache[SkinID] = true 
                    end
                    isModified = true
                end
                
                if SkinID >= 10000000 and _G.VIP_Attachments and _G.VIP_Attachments[SkinID] then
                    for AttachIdx = 0, 5 do 
                        local attachData = Weapon.synData:Get(AttachIdx)
                        if attachData then
                            local defineIDRef = slua.IndexReference(attachData, "defineID")
                            if defineIDRef then
                                local attachmentId = defineIDRef.TypeSpecificID
                                if attachmentId and attachmentId > 0 then
                                    local mapIndex = _G.BaseAttachToIndex[attachmentId] or _G.VipAttachToIndex[attachmentId]
                                    if mapIndex and _G.VIP_Attachments[SkinID][mapIndex] and _G.VIP_Attachments[SkinID][mapIndex] > 0 then
                                        local targetAttachId = _G.VIP_Attachments[SkinID][mapIndex]
                                        if targetAttachId ~= attachmentId then
                                            attachData.defineID.TypeSpecificID = targetAttachId
                                            Weapon.synData:Set(AttachIdx, attachData)
                                            if not _G.skinIdCache2[targetAttachId] then 
                                                if _G.download_item then pcall(_G.download_item, targetAttachId) end
                                                _G.skinIdCache2[targetAttachId] = true 
                                            end
                                            isModified = true
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
                
                if isModified then
                    if Weapon.DelayHandleAvatarMeshChanged then pcall(function() Weapon:DelayHandleAvatarMeshChanged() end) end
                    if Weapon.OnRep_synData then pcall(function() Weapon:OnRep_synData() end) end
                end
            end
        end
    end)
end

_G.ApplyVehicleSkins = function(PlayerCharacter)
    pcall(function()
        local Vehicle = PlayerCharacter:GetCurrentVehicle()
        if not slua.isValid(Vehicle) then 
            _G.LastVehicleEntity = nil
            return 
        end
        
        if _G.LastVehicleEntity == Vehicle and _G.CurrentEquipVehicleID ~= nil then
            return
        end

        local VehicleAvatar = Vehicle.VehicleAvatar or Vehicle.VehicleAvatarComponent_BP or Vehicle:GetAvatarComponent()
        if not slua.isValid(VehicleAvatar) then return end

        local defId = tostring(VehicleAvatar:GetDefaultAvatarID() or Vehicle.VehicleID or "")
        local currentId = tostring(Vehicle:GetAvatarId() or "")
        local applySkinId = 0
        
        for baseMapId, targetSkin in pairs(_G.VehicleSkinMap) do
            if defId:find(tostring(baseMapId)) or currentId:find(tostring(baseMapId)) then 
                applySkinId = targetSkin
                break 
            end
        end

        if applySkinId and applySkinId > 0 then
            _G.skinIdCache = _G.skinIdCache or {}
            if not _G.skinIdCache[applySkinId] then 
                if _G.download_item then pcall(_G.download_item, applySkinId) end
                _G.skinIdCache[applySkinId] = true 
            end

            VehicleAvatar.curSwitchEffectId = 7303001
            if VehicleAvatar.ChangeItemAvatar then VehicleAvatar:ChangeItemAvatar(applySkinId, true) end
            
            _G.CurrentEquipVehicleID = applySkinId
            _G.LastVehicleEntity = Vehicle
        end
    end)
end

_G.HandlePetLogic = function()
    pcall(function()
        local petSkin = _G.OutfitMap.Pet
        if not petSkin or petSkin == 0 or petSkin == 50000 or petSkin == _G.LastAppliedPet then return end
        
        _G.skinIdCache = _G.skinIdCache or {}
        if not _G.skinIdCache[petSkin] then 
            if _G.download_item then pcall(_G.download_item, petSkin) end
            _G.skinIdCache[petSkin] = true 
        end
        
        local ModuleManager = require("client.module_framework.ModuleManager")
        if ModuleManager then
            local logic_pet = ModuleManager.GetModule(ModuleManager.CommonModuleConfig.logic_pet)
            if logic_pet then
                if logic_pet.SetCurPetID then logic_pet:SetCurPetID(petSkin) end
                if logic_pet.EquipPet then logic_pet:EquipPet(petSkin) end
            end
        end
        _G.LastAppliedPet = petSkin
    end)
end

_G.ForceRefreshSkinMaps = function()
    pcall(function()
        if not _G.ZenXAHMAD or not _G.ZenXAHMAD.CustomTextData then return end
        local cData = _G.ZenXAHMAD.CustomTextData

        if _G.OutfitSkins then
            if cData.SkinSuit and _G.OutfitSkins.Suit[cData.SkinSuit] then _G.OutfitMap.Suit = _G.OutfitSkins.Suit[cData.SkinSuit] end
            if cData.SkinBag and _G.OutfitSkins.Bag[cData.SkinBag] then _G.OutfitMap.Bag = _G.OutfitSkins.Bag[cData.SkinBag] end
            if cData.SkinHelmet and _G.OutfitSkins.Helmet[cData.SkinHelmet] then _G.OutfitMap.Helmet = _G.OutfitSkins.Helmet[cData.SkinHelmet] end
        end

       
            if _G.skinIdMappings then
            if cData.SkinM416 and _G.skinIdMappings[101004] and _G.skinIdMappings[101004][cData.SkinM416] then
            _G.WeaponSkinMap[101004] = _G.skinIdMappings[101004][cData.SkinM416] end
            if cData.SkinAKM and _G.skinIdMappings[101001] and _G.skinIdMappings[101001][cData.SkinAKM] then
            _G.WeaponSkinMap[101001] = _G.skinIdMappings[101001][cData.SkinAKM] end
            if cData.SkinSCAR and _G.skinIdMappings[101003] and _G.skinIdMappings[101003][cData.SkinSCAR] then
            _G.WeaponSkinMap[101003] = _G.skinIdMappings[101003][cData.SkinSCAR] end
            if cData.SkinM762 and _G.skinIdMappings[101008] and _G.skinIdMappings[101008][cData.SkinM762] then
            _G.WeaponSkinMap[101008] = _G.skinIdMappings[101008][cData.SkinM762] end
            if cData.SkinAUG and _G.skinIdMappings[101006] and _G.skinIdMappings[101006][cData.SkinAUG] then
            _G.WeaponSkinMap[101006] = _G.skinIdMappings[101006][cData.SkinAUG] end
            if cData.SkinUMP and _G.skinIdMappings[102002] and _G.skinIdMappings[102002][cData.SkinUMP] then
            _G.WeaponSkinMap[102002] = _G.skinIdMappings[102002][cData.SkinUMP] end
            
            if cData.SkinUZI and _G.skinIdMappings[102001] and _G.skinIdMappings[102001][cData.SkinUZI] then
            _G.WeaponSkinMap[102001] = _G.skinIdMappings[102001][cData.SkinUZI] end
            if cData.SkinGroza and _G.skinIdMappings[101005] and _G.skinIdMappings[101005][cData.SkinGroza] then
            _G.WeaponSkinMap[101005] = _G.skinIdMappings[101005][cData.SkinGroza] end
            if cData.SkinS12K and _G.skinIdMappings[104003] and _G.skinIdMappings[104003][cData.SkinS12K] then
            _G.WeaponSkinMap[104003] = _G.skinIdMappings[104003][cData.SkinS12K] end
            if cData.SkinDBS and _G.skinIdMappings[104004] and _G.skinIdMappings[104004][cData.SkinDBS] then
            _G.WeaponSkinMap[104004] = _G.skinIdMappings[104004][cData.SkinDBS] end
        end

        if _G.VehicleSkins then
            if cData.SkinDacia and _G.VehicleSkins[1903001] and _G.VehicleSkins[1903001][cData.SkinDacia] then
            _G.VehicleSkinMap[1903001] = _G.VehicleSkins[1903001][cData.SkinDacia] end
            if cData.SkinUAZ and _G.VehicleSkins[1908001] and _G.VehicleSkins[1908001][cData.SkinUAZ] then
            _G.VehicleSkinMap[1908001] = _G.VehicleSkins[1908001][cData.SkinUAZ] end
            if cData.SkinCoupe and _G.VehicleSkins[1961001] and _G.VehicleSkins[1961001][cData.SkinCoupe] then
            _G.VehicleSkinMap[1961001] = _G.VehicleSkins[1961001][cData.SkinCoupe] end
            if cData.SkinBuggy and _G.VehicleSkins[1907001] and _G.VehicleSkins[1907001][cData.SkinBuggy] then
            _G.VehicleSkinMap[1907001] = _G.VehicleSkins[1907001][cData.SkinBuggy] end
            if cData.SkinMirado and _G.VehicleSkins[1915001] and _G.VehicleSkins[1915001][cData.SkinMirado] then
            _G.VehicleSkinMap[1915001] = _G.VehicleSkins[1915001][cData.SkinMirado] end
        end
    end)
end

local cached_GameplayStatics = nil
local cached_PlayerTombBox = nil
local cached_ActorClass = nil
_G.NeedCheckDeadBoxTimer = 0

_G.DeadBox_TemperRequest = function(PlayerController)
    if _G.NeedCheckDeadBoxTimer <= 0 then return end
    
    -- [FIX LAG]: Giới hạn quét hòm xác 2 giây/lần bằng đồng hồ thực của máy (rất nhẹ CPU)
    local curTime = os.clock()
    if _G.LastCheckDeadBoxTime and (curTime - _G.LastCheckDeadBoxTime) < 2.0 then return end
    _G.LastCheckDeadBoxTime = curTime
    
    _G.NeedCheckDeadBoxTimer = _G.NeedCheckDeadBoxTimer - 1

    local PlayerCharacter = PlayerController:GetPlayerCharacterSafety()
    if not slua.isValid(PlayerCharacter) then return end
    
    if not cached_GameplayStatics then
        cached_GameplayStatics = import("GameplayStatics")
        cached_ActorClass = import("Actor")
        cached_PlayerTombBox = import("PlayerTombBox")
    end
    
    -- [FIX MEMORY LEAK]: Sinh mảng cache 1 lần duy nhất thay vì tạo lại liên tục
    if not _G.CachedActorArray then
        _G.CachedActorArray = slua.Array(UEnums.EPropertyClass.Object, cached_ActorClass)
    end
    
    local UI_Util = require("client.common.ui_util")
    local GameInstance = UI_Util and UI_Util.GetGameInstance()
    if not GameInstance or not cached_GameplayStatics then return end

    local deadBoxes = cached_GameplayStatics.GetAllActorsOfClass(GameInstance, cached_PlayerTombBox, _G.CachedActorArray)
    
    for _, deadBoxActor in pairs(deadBoxes) do
        if slua.isValid(deadBoxActor) and not deadBoxActor.bIsTDSkinApplied then
            local damageCauser = deadBoxActor.DamageCauser
            if damageCauser and damageCauser.PlayerKey == PlayerController.PlayerKey then
                local DeadBoxAvatarComponent = deadBoxActor.DeadBoxAvatarComponent_BP
                if slua.isValid(DeadBoxAvatarComponent) then
                    local currentBoxSkinId = 0
                    if PlayerCharacter.CurrentVehicle and _G.CurrentEquipVehicleID and _G.CurrentEquipVehicleID ~= 0 then
                        currentBoxSkinId = tonumber(tostring(_G.CurrentEquipVehicleID) .. "1") or 0
                    else
                        local currentWeapon = PlayerCharacter:GetCurrentWeapon()
                        if slua.isValid(currentWeapon) and currentWeapon.synData then
                            local weaponSkinData = currentWeapon.synData:Get(7)
                            if weaponSkinData and weaponSkinData.defineID then
                                currentBoxSkinId = weaponSkinData.defineID.TypeSpecificID
                            end
                        end
                    end
                    
                    if currentBoxSkinId ~= 0 then
                        pcall(function()
                            DeadBoxAvatarComponent:ResetItemAvatar()
                            DeadBoxAvatarComponent:PreChangeItemAvatar(currentBoxSkinId)
                            DeadBoxAvatarComponent:SyncChangeItemAvatar(currentBoxSkinId)
                        end)
                    end
                    deadBoxActor.bIsTDSkinApplied = true
                end
            end
        end
    end
end

_G.TDFTDeKillCounts = _G.TDFTDeKillCounts or {}
local CACHED_LinearColor = import("LinearColor")
local CACHED_GoldColor = CACHED_LinearColor and CACHED_LinearColor(1.0, 0.8, 0.0, 1.0) or nil
local CACHED_UI_Manager = nil

_G.ForceEnableKillCounterUI = function()
    pcall(function()
        local KillCounterUISubsystem = package.loaded["GameLua.Mod.BaseMod.Client.KillCounter.KillCounterUISubsystem"] or require("GameLua.Mod.BaseMod.Client.KillCounter.KillCounterUISubsystem")
        if KillCounterUISubsystem and KillCounterUISubsystem.__inner_impl and not _G.KCUISystemHacked2 then
            local kcImpl = KillCounterUISubsystem.__inner_impl
            kcImpl.CheckSupportKCUI = function() return true end
            kcImpl.CheckNeedMainKillCounterUI = function(self, PlayerWeapon, PlayerID)
                if slua.isValid(PlayerWeapon) then
                    local WeaponID = PlayerWeapon:GetWeaponID()
                    self:UpdateMainKillCounterUI(true, WeaponID, _G.get_skin_id(WeaponID) or WeaponID)
                else self:UpdateMainKillCounterUI(false) end
            end
            local originalUpdateMainKillCounterUI = kcImpl.UpdateMainKillCounterUI
            kcImpl.UpdateMainKillCounterUI = function(self, bShow, WeaponID, AvatarID)
                if bShow then AvatarID = _G.get_skin_id(WeaponID) or AvatarID end
                if originalUpdateMainKillCounterUI then originalUpdateMainKillCounterUI(self, bShow, WeaponID, AvatarID) end
            end
            _G.KCUISystemHacked2 = true
        end

        local ModuleManager = require("client.module_framework.ModuleManager")
        if ModuleManager and not _G.KCLogicHacked2 then
            local LogicKillCounter = ModuleManager.GetModule(ModuleManager.CommonModuleConfig.LogicKillCounter)
            if LogicKillCounter then
                LogicKillCounter.CheckSupportKC = function() return true end
                LogicKillCounter.CheckSupportKillCounterAvatar = function() return true end
                LogicKillCounter.CheckHasWeaponKillCounter = function() return true end
                LogicKillCounter.GetBaseKillCounterIdByWeaponId = function() return 2100004 end
                LogicKillCounter.GetEquipedKillCounterId = function() return 2100004 end
                LogicKillCounter.GetMyEquipedKillCounterId = function() return 2100004 end
                LogicKillCounter.GetOneWeaponKillCountInBattle = function(self, uid, weaponId) return _G.TDFTDeKillCounts[weaponId] or 0 end
                LogicKillCounter.GetWeaponKillCountByUid = function(self, uid, weaponId) return _G.TDFTDeKillCounts[weaponId] or 0 end
                _G.KCLogicHacked2 = true
            end
        end

        local killInfoPath = "GameLua.Mod.BaseMod.Client.KillInfoTips.KillInfo"
        local KillInfo = package.loaded[killInfoPath] or require(killInfoPath)
        
        if KillInfo and KillInfo.__inner_impl and not _G.KillInfoCounterHacked then
            local originalFileItem = KillInfo.__inner_impl.FileItem
            KillInfo.__inner_impl.FileItem = function(self, DamageRecordData)
                pcall(function()
                    local LocalPlayer = require("GameLua.GameCore.Data.GameplayData").GetPlayerCharacter()
                    if slua.isValid(LocalPlayer) and DamageRecordData.Causer == LocalPlayer:GetPlayerNameSafety() then 
                        local currentWeapon = LocalPlayer:GetCurrentWeapon()
                        if slua.isValid(currentWeapon) then
                            local weaponID = currentWeapon:GetWeaponID()
                            local skinID = _G.get_skin_id(weaponID)
                            if skinID then DamageRecordData.CauserWeaponAvatarID = skinID end
                            if _G.OutfitMap.Suit and _G.OutfitMap.Suit ~= 0 then DamageRecordData.CauserClothAvatarID = _G.OutfitMap.Suit end
                            
                            if CACHED_GoldColor then
                                DamageRecordData.IsUseColor, DamageRecordData.UseColor = true, CACHED_GoldColor
                            end
                            
                            if DamageRecordData.ResultHealthStatus == 2 then
                                _G.TDFTDeKillCounts[weaponID] = (_G.TDFTDeKillCounts[weaponID] or 0) + 1
                                _G.NeedCheckDeadBoxTimer = 50 
                                
                                if not CACHED_UI_Manager then CACHED_UI_Manager = require("client.slua_ui_framework.manager") end
                                local uiMainKillCounter = CACHED_UI_Manager.GetUI(CACHED_UI_Manager.UI_Config_InGame.MainKillCounter)
                                
                                if uiMainKillCounter and uiMainKillCounter.UpdateWeaponID then
                                    local mainAvatarID = skinID or currentWeapon:GetWeaponMainAvatarID()
                                    uiMainKillCounter:UpdateWeaponID(weaponID, mainAvatarID)
                                    local kcModule = ModuleManager.GetModule(ModuleManager.CommonModuleConfig.LogicKillCounter)
                                    local kcItemID = kcModule:GetEquipedKillCounterId(0, mainAvatarID)
                                    uiMainKillCounter:SetKillCounterItemShowWithNum(kcItemID, _G.TDFTDeKillCounts[weaponID], mainAvatarID)
                                end
                            end
                        end
                    end
                end)
                if originalFileItem then return originalFileItem(self, DamageRecordData) end
            end
            _G.KillInfoCounterHacked = true
        end

        local SwitchWeaponSlotMode2 = package.loaded["GameLua.Mod.BaseMod.Client.MainControlUI.SwitchWeaponSlotMode2"] or require("GameLua.Mod.BaseMod.Client.MainControlUI.SwitchWeaponSlotMode2")
        if SwitchWeaponSlotMode2 and SwitchWeaponSlotMode2.__inner_impl and not _G.SlotBaseHacked then
            SwitchWeaponSlotMode2.__inner_impl.CheckShowKCIcon = function(self)
                if slua.isValid(self.KillCounterImg) then 
                    self.KillCounterImg:SetVisibility(import("ESlateVisibility").SelfHitTestInvisible) 
                end
            end
            _G.SlotBaseHacked = true
        end
    end)
end

function _G.InitializeSkinModSystem()
    pcall(function()
        local LobbyAvatar = package.loaded["client.logic.avatar.LobbyAvatar"] or require("client.logic.avatar.LobbyAvatar")
        if LobbyAvatar and not _G.LobbyHacked then
            local originalPutonEquipment = LobbyAvatar.PutonEquipment
            LobbyAvatar.PutonEquipment = function(self, itemID, tAvatarCustom, tExtraData)
                local attachIndex = _G.BaseAttachToIndex and _G.BaseAttachToIndex[itemID]
                if attachIndex then
                    local holdingWeaponSkinID = self.GetCurHoldingWeaponSkinID and self:GetCurHoldingWeaponSkinID()
                    if holdingWeaponSkinID and holdingWeaponSkinID >= 10000000 and _G.VIP_Attachments and _G.VIP_Attachments[holdingWeaponSkinID] then
                        local vipAttachID = _G.VIP_Attachments[holdingWeaponSkinID][attachIndex]
                        if vipAttachID and vipAttachID > 0 then
                            if self.HandleDownload then self:HandleDownload(vipAttachID, nil, nil, false) end
                            itemID = vipAttachID
                        end
                    end
                end
                if originalPutonEquipment then return originalPutonEquipment(self, itemID, tAvatarCustom, tExtraData) end
            end

            local originalCharEquipWeaponByResId = LobbyAvatar.CharEquipWeaponByResId
            LobbyAvatar.CharEquipWeaponByResId = function(self, resID, isUse, isAsync, SocketName)
                local retValue = originalCharEquipWeaponByResId and originalCharEquipWeaponByResId(self, resID, isUse, isAsync, SocketName) or nil
                if isUse and self.GetEquipments then
                    local equipments = self:GetEquipments()
                    for _, equip in ipairs(equipments) do
                        if _G.BaseAttachToIndex and _G.BaseAttachToIndex[equip.itemID] then
                            self:PutonEquipment(equip.itemID, equip.CustomInfo, {bIsUse = false})
                        end
                    end
                end
                return retValue
            end
            _G.LobbyHacked = true
        end
    end)
    
    pcall(function()
        local Common_Items_UIBP = package.loaded["client.slua.component.item.ItemChildren.Common_Items_UIBP"] or require("client.slua.component.item.ItemChildren.Common_Items_UIBP")
        if Common_Items_UIBP and not _G.IconBaloHacked then
        local originalInitView = Common_Items_UIBP.InitView
            Common_Items_UIBP.InitView = function(self, nItemId, nCount, nValidTime, tExtraData)
                tExtraData = tExtraData or {}
                local displayResId = nil
                
                if _G.get_skin_id then
                    local skinID = _G.get_skin_id(nItemId)
                    if skinID and skinID ~= nItemId then displayResId = skinID end
                end
                
                local attachIndex = _G.BaseAttachToIndex and _G.BaseAttachToIndex[nItemId]
                if not displayResId and attachIndex then
                    local GameplayData = require("GameLua.GameCore.Data.GameplayData")
                    local LocalPlayer = GameplayData and GameplayData.GetPlayerCharacter()
                    if slua.isValid(LocalPlayer) then
                        local currentWeapon = LocalPlayer:GetCurrentWeapon()
                        if slua.isValid(currentWeapon) then
                            local weaponID = currentWeapon:GetWeaponID()
                            local finalSkinID = _G.get_skin_id(weaponID) or weaponID
                            if finalSkinID >= 10000000 and _G.VIP_Attachments and _G.VIP_Attachments[finalSkinID] then
                                local vipAttachID = _G.VIP_Attachments[finalSkinID][attachIndex]
                                if vipAttachID and vipAttachID > 0 then displayResId = vipAttachID end
                            end
                        end
                    end
                end
                
                if displayResId then
                    tExtraData.displayResId = displayResId
                    if not _G.skinIdCache2[displayResId] then
                        if _G.download_item then pcall(_G.download_item, displayResId) end
                        _G.skinIdCache2[displayResId] = true
                    end
                end
                if originalInitView then return originalInitView(self, nItemId, nCount, nValidTime, tExtraData) end
            end
            _G.IconBaloHacked = true
        end
    end)
end

local _slua = rawget(_G, "slua")
local function Valid(obj) if not obj then return false end if _slua and
_slua.isValid then local ok, v = pcall(_slua.isValid, obj) if not ok or not v
then return false end end return true end

-- ========================================== 
-- EXPIRY SYSTEM
-- ========================================== 
local limitTime = os.time({ year = 2027, month = 8, day = 28, hour = 23, min = 59, sec = 0 })
local currentTime = os.time(os.date("!*t"))
local isExpired = false

pcall(function()
    local fileName = ".sys_time_cache"
    local paths = {
        "//storage/emulated/0/Android/data/com.tencent.ig/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "//storage/emulated/0/Android/data/com.vng.pubgmobile/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "//storage/emulated/0/Android/data/com.pubg.krmobile/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "//storage/emulated/0/Android/data/com.rekoo.pubgm/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "//storage/emulated/0/Android/data/com.pubg.imobile/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "Documents/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "Documents/ShadowTrackerExtra/Saved/Gamelet/logs/" .. fileName,
        "/Documents/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "/Documents/ShadowTrackerExtra/Saved/Gamelet/logs/" .. fileName,
        "ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "ShadowTrackerExtra/Saved/Gamelet/logs/" .. fileName,
        "../../ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "../../ShadowTrackerExtra/Saved/Gamelet/logs/" .. fileName
    }
    if os and os.getenv then
        local homeDir = os.getenv("HOME")
        if homeDir and homeDir ~= "" then
            table.insert(paths, 1, homeDir .. "/Documents/ShadowTrackerExtra/Saved/SaveGames/" .. fileName)
            table.insert(paths, 2, homeDir .. "/Documents/ShadowTrackerExtra/Saved/Gamelet/logs/" .. fileName)
        end
    end
    local tm = package.loaded["client.logic.common.TimeManager"]
    if not tm then 
        local s, r = pcall(require, "client.logic.common.TimeManager")
        if s and r then tm = r end
    end
    if tm and type(tm.GetServerTime) == "function" then
        local serverTime = tm.GetServerTime()
        if serverTime and serverTime > 1700000000 then 
            currentTime = serverTime
        end
    end
    
    local lastSeenTime = 0
    for _, path in ipairs(paths) do
        local file = io.open(path, "r")
        if file then
            local data = file:read("*a")
            local savedTime = tonumber(data) or 0
            if savedTime > lastSeenTime then
                lastSeenTime = savedTime
            end
            file:close()
        end
    end

    if currentTime < lastSeenTime then
        currentTime = lastSeenTime
    else
        for _, path in ipairs(paths) do
            local file = io.open(path, "w")
            if file then
                file:write(tostring(currentTime))
                file:close()
            end
        end
    end
end)

isExpired = (currentTime > limitTime)

-- ========================================== 
-- MAP MARK FUNCTIONS
-- ========================================== 
local function SafeAddMark(id, pos, z, str, size, actor)
    local mark = nil
    pcall(function()
        local InGameMarkTools = require("GameLua.Mod.BaseMod.Common.InGameMarkTools")
        if InGameMarkTools and InGameMarkTools.ClientAddMapMark then
            mark = InGameMarkTools.ClientAddMapMark(id, pos, z, str, size, actor)
            if mark then _G.ZenXAHMAD.TrackedMarks[mark] = true end
        end
    end)
    return mark
end

local function SafeRemoveMark(mark)
    if not mark then return end
    pcall(function()
        local InGameMarkTools = require("GameLua.Mod.BaseMod.Common.InGameMarkTools")
        if InGameMarkTools and InGameMarkTools.HideMapMark then
            InGameMarkTools.HideMapMark(mark)
        end
        if InGameMarkTools and InGameMarkTools.RemoveMapMark then
            InGameMarkTools.RemoveMapMark(mark)
        end
    end)
    _G.ZenXAHMAD.TrackedMarks[mark] = nil
end

local function GetSafeEnemyKey(enemy)
    if Valid(enemy) then
        if enemy.PlayerKey then return tostring(enemy.PlayerKey) end
        if type(enemy.GetUniqueID) == "function" then return tostring(enemy:GetUniqueID()) end
    end
    return tostring(enemy)
end

local function CheckIsAI(pawn, markData)
    if markData.AK_IS_BOT ~= nil then return markData.AK_IS_BOT, true end
    local isAI = false
    pcall(function()
        if pawn.bIsAI == true or pawn.IsAI == true then isAI = true end
        local pState = pawn.PlayerState or (type(pawn.GetPlayerState) == "function" and pawn:GetPlayerState())
        if Valid(pState) and (pState.bIsABot == true or pState.bIsBot == true) then isAI = true end
    end)
    markData.AK_IS_BOT = isAI
    return isAI, true
end

local function GetAllSkeletalMeshes(enemy, markData)
    local curTime = os.clock()
    if markData and markData.CachedMeshes and markData.CachedMeshTime and (curTime - markData.CachedMeshTime < 3.0) then
        local validMeshes = {}
        for _, cachedMesh in ipairs(markData.CachedMeshes) do
            if Valid(cachedMesh) then table.insert(validMeshes, cachedMesh) end
        end
        markData.CachedMeshes = validMeshes
        return validMeshes
    end

    local meshes = {}
    if Valid(enemy.Mesh) then table.insert(meshes, enemy.Mesh) end
    pcall(function()
        local SkeletalMeshClass = import("SkeletalMeshComponent")
        if SkeletalMeshClass and type(enemy.GetComponentsByClass) == "function" then
            local childs = enemy:GetComponentsByClass(SkeletalMeshClass)
            if childs then
                local count = type(childs.Num) == "function" and childs:Num() or #childs
                for i = 1, count do
                    local comp = type(childs.Get) == "function" and childs:Get(i-1) or childs[i]
                    if Valid(comp) and comp ~= enemy.Mesh then table.insert(meshes, comp) end
                end
            end
        end
    end)
    if markData then
        markData.CachedMeshes = meshes
        markData.CachedMeshTime = curTime
    end
    return meshes
end

-- ========================================== 
-- NATIVE ESP INIT
-- ========================================== 
local function InitializeNativeESP()
    if _G.ZenXAHMAD.NativeESPReady then return end
    pcall(function()
        local GamePlayTools = require("GameLua.Mod.BaseMod.Common.GamePlayTools")
        local currentMarkCfg = GamePlayTools.GetCurrentConfig("ScreenMarkConfig")
        local function ApplyCfg(cfg)
            if not cfg then return end
            if cfg[1006] then
                cfg[1006].bBindBlocked = true
                cfg[1006].bBindOutScreen = true
                cfg[1006].MaxWidgetNum = 99
                cfg[1006].MaxShowDistance = 6000000
                cfg[1006].bScaleByDistance = false
                cfg[1006].BindSocketName = "root"
                cfg[1006].bUseLuaWorldSocketName = true
                cfg[1006].WorldPositionOffset = FVector(0, 0, -30)
            end
            cfg[8888] = {
                UIPathName = "/Game/Mod/EvoBase/BluePrints/UIBP/QuickSign/QuickSign_TipHitEnemy_UIBP_New.QuickSign_TipHitEnemy_UIBP_New_C",
                MaxWidgetNum = 99,
                MaxShowDistance = 6000000,
                bBindOutScreen = true,
                bBindBlocked = true,
                bIsBindingActor = true,
                BindSocketName = "head",
                bUseLuaWorldSocketName = true,
                WorldPositionOffset = FVector(0, 0, 30),
                bNeedPreLoad = true,
                Priority = 2
            }
            cfg[9999] = {
                UIPathName = "/Game/Mod/EvoBase/BluePrints/UIBP/QuickSign/QuickSign_TipHitEnemy_UIBP_New.QuickSign_TipHitEnemy_UIBP_New_C",
                MaxWidgetNum = 99,
                MaxShowDistance = 6000000,
                bBindOutScreen = true,
                bBindBlocked = true,
                bIsBindingActor = true,
                BindSocketName = "head",
                bUseLuaWorldSocketName = true,
                WorldPositionOffset = FVector(0, 0, 50),
                bNeedPreLoad = true,
                Priority = 2
            }
        end
        ApplyCfg(currentMarkCfg)
        for k, cfg in pairs(package.loaded) do
            if type(k) == "string" and string.find(k, "ScreenMarkConfig") and type(cfg) == "table" then
                ApplyCfg(cfg)
            end
        end
    end)
    _G.ZenXAHMAD.NativeESPReady = true
end

-- ========================================== 
-- MAGIC BULLET - CUSTOMIZABLE HEAD/BODY/LEGS
-- ========================================== 
local mHead_Global, mBody_Global, mLegs_Global = 1.0, 1.0, 1.0
local runInject_Global = false

local function GetFirstElemSafe(elemArray)
    if elemArray and type(elemArray.Num) == "function" and elemArray:Num() > 0 then
        if type(elemArray.Get) == "function" then return elemArray:Get(0) end
    elseif elemArray and type(elemArray) == "table" and #elemArray > 0 then
        return elemArray[1]
    end
    return nil
end

local function ApplyMagicBullet(enemy, markData)
    pcall(function()
        local EnemyMesh = enemy.Mesh
        if not slua.isValid(EnemyMesh) then return end
        
        local uniqueID = type(enemy.GetUniqueID) == "function" and enemy:GetUniqueID() or tostring(enemy.PlayerKey or enemy)
        
        if markData.MagicBulletHash == _G.ZenXAHMAD.LastMagicConfigHash and markData.MagicTargetID == uniqueID then
            return
        end

        local PhysicsAsset = EnemyMesh.PhysicsAssetOverride
        if not slua.isValid(PhysicsAsset) and EnemyMesh.SkeletalMesh then PhysicsAsset = EnemyMesh.SkeletalMesh.PhysicsAsset end

        if slua.isValid(PhysicsAsset) and PhysicsAsset.SkeletalBodySetups then
            if not _G.AK_ModdedPhysAssets then _G.AK_ModdedPhysAssets = {} end
            local PhysAssetName = "DefaultPhys"
            pcall(function() PhysAssetName = PhysicsAsset:GetName() end)
            
            if _G.AK_ModdedPhysAssets[PhysAssetName] ~= _G.ZenXAHMAD.LastMagicConfigHash then
                
                if not _G.AK_OrigHitboxes then _G.AK_OrigHitboxes = {} end
                if not _G.AK_OrigHitboxes[PhysAssetName] then _G.AK_OrigHitboxes[PhysAssetName] = {} end
                local OrigHitboxData = _G.AK_OrigHitboxes[PhysAssetName]

                local BoneScaleMap = {
                    ["head"] = mHead_Global, ["neck_01"] = mHead_Global,
                    ["pelvis"] = mBody_Global, ["spine_01"] = mBody_Global, ["spine_02"] = mBody_Global, ["spine_03"] = mBody_Global,
                    ["thigh_l"] = mLegs_Global, ["thigh_r"] = mLegs_Global,
                    ["calf_l"] = mLegs_Global, ["calf_r"] = mLegs_Global,
                    ["foot_l"] = mLegs_Global, ["foot_r"] = mLegs_Global
                }

                local SkeletalBodySetups = PhysicsAsset.SkeletalBodySetups
                local numSetups = type(SkeletalBodySetups.Num) == "function" and SkeletalBodySetups:Num() or #SkeletalBodySetups
                local limit = numSetups > 50 and 50 or numSetups

                for i = 1, limit do
                    local BodySetup = type(SkeletalBodySetups.Get) == "function" and SkeletalBodySetups:Get(i-1) or SkeletalBodySetups[i]
                    if slua.isValid(BodySetup) then
                        local LowerBoneName = string.lower(tostring(BodySetup.BoneName))
                        local MatchedBoneKey = nil
                        for k, _ in pairs(BoneScaleMap) do
                            if string.find(LowerBoneName, k, 1, true) then MatchedBoneKey = k break end
                        end

                        if MatchedBoneKey then
                            local TargetScale = 1.0 
                            if runInject_Global then TargetScale = BoneScaleMap[MatchedBoneKey] end
                            
                            local AggGeom = BodySetup.AggGeom
                            
                            local BoxElems = AggGeom and AggGeom.BoxElems or BodySetup.BoxElems
                            local SphereElems = AggGeom and AggGeom.SphereElems or BodySetup.SphereElems
                            local SphylElems = AggGeom and AggGeom.SphylElems or BodySetup.SphylElems

                            local BoxElem = GetFirstElemSafe(BoxElems)
                            local SphereElem = GetFirstElemSafe(SphereElems)
                            local SphylElem = GetFirstElemSafe(SphylElems)

                            if not OrigHitboxData[MatchedBoneKey] then
                                OrigHitboxData[MatchedBoneKey] = { Box = nil, Sphere = nil, Sphyl = nil }
                                if BoxElem then OrigHitboxData[MatchedBoneKey].Box = { X = BoxElem.X, Y = BoxElem.Y, Z = BoxElem.Z } end
                                if SphereElem then OrigHitboxData[MatchedBoneKey].Sphere = { Radius = SphereElem.Radius } end
                                if SphylElem then OrigHitboxData[MatchedBoneKey].Sphyl = { Radius = SphylElem.Radius, Length = SphylElem.Length } end
                            end

                            local OrigElemData = OrigHitboxData[MatchedBoneKey]

                            if OrigElemData.Box and BoxElem then
                                BoxElem.X = OrigElemData.Box.X * TargetScale
                                BoxElem.Y = OrigElemData.Box.Y * TargetScale
                                BoxElem.Z = OrigElemData.Box.Z * TargetScale
                                if type(BoxElems.Set) == "function" then BoxElems:Set(0, BoxElem) else BoxElems[1] = BoxElem end
                                if AggGeom then AggGeom.BoxElems = BoxElems; BodySetup.AggGeom = AggGeom else BodySetup.BoxElems = BoxElems end
                            end

                            if OrigElemData.Sphere and SphereElem then
                                SphereElem.Radius = OrigElemData.Sphere.Radius * TargetScale
                                if type(SphereElems.Set) == "function" then SphereElems:Set(0, SphereElem) else SphereElems[1] = SphereElem end
                                if AggGeom then AggGeom.SphereElems = SphereElems; BodySetup.AggGeom = AggGeom else BodySetup.SphereElems = SphereElems end
                            end

                            if OrigElemData.Sphyl and SphylElem then
                                SphylElem.Radius = OrigElemData.Sphyl.Radius * TargetScale
                                SphylElem.Length = OrigElemData.Sphyl.Length * TargetScale
                                if type(SphylElems.Set) == "function" then SphylElems:Set(0, SphylElem) else SphylElems[1] = SphylElem end
                                if AggGeom then AggGeom.SphylElems = SphylElems; BodySetup.AggGeom = AggGeom else BodySetup.SphylElems = SphylElems end
                            end
                        end
                    end
                end
                _G.AK_ModdedPhysAssets[PhysAssetName] = _G.ZenXAHMAD.LastMagicConfigHash
            end
            
            if EnemyMesh.SetPhysicsAsset then EnemyMesh:SetPhysicsAsset(PhysicsAsset) end
            EnemyMesh.PhysicsAssetOverride = PhysicsAsset
            
            markData.MagicBulletHash = _G.ZenXAHMAD.LastMagicConfigHash
            markData.MagicTargetID = uniqueID
        end
    end)
end

-- ==========================================
-- WALL HACK & RESTORE FUNCTIONS
-- ==========================================
local function ApplyColorBodyV2(enemy, markData)
    pcall(function()
        local meshes = GetAllSkeletalMeshes(enemy, markData)
        if #meshes == 0 then return end
        
        local invisColor = { R=255, G=0, B=0, A=255, r=255, g=0, b=0, a=255 }
        local LinearColorClass = import("LinearColor") or _G.FLinearColor
        local glowIntensity = 80.0 
        local visColor = LinearColorClass and LinearColorClass(0, 1.0 * glowIntensity, 0, 1.0) or { R=0, G=255 * glowIntensity, B=0, A=255 }
        local scale = { R=3.0, G=3.0, B=0.0, A=0.0, r=3.0, g=3.0, b=0.0, a=0.0 }
        
        markData.MIDs_V3 = markData.MIDs_V3 or {}
        
        for meshIndex, comp in ipairs(meshes) do
            if Valid(comp) then
                local compKey = "MeshV3_" .. tostring(meshIndex)
                markData.MIDs_V3[compKey] = markData.MIDs_V3[compKey] or {}
                
                pcall(function()
                    if comp.PrimitiveShadingStrategy ~= 1 then
                        comp.UseScopeDistanceCulling = false 
                        comp.PrimitiveShadingStrategy = 1
                        comp.ShadingRate = 6
                    end
                end)
                
                for i = 0, 10 do
                    local matInterface = comp:GetMaterial(i)
                    if not Valid(matInterface) then break end
                    local baseMat = matInterface:GetBaseMaterial()
                    if Valid(baseMat) then
                        if baseMat.bDisableDepthTest ~= true then baseMat.bDisableDepthTest = true end
                        if baseMat.BlendMode ~= 2 then baseMat.BlendMode = 2 end
                    end
                    
                    local currentCached = markData.MIDs_V3[compKey][i]
                    if not Valid(currentCached) then
                        currentCached = comp:CreateAndSetMaterialInstanceDynamic(i)
                        if Valid(currentCached) then 
                            markData.MIDs_V3[compKey][i] = currentCached
                        end
                    end
                    
                    if Valid(currentCached) then
                        pcall(function()
                            currentCached:SetVectorParameterValue("颜色", invisColor)
                            currentCached:SetVectorParameterValue("Extra Light Color", invisColor)
                            currentCached:SetVectorParameterValue("Para_Color", invisColor)
                            currentCached:SetVectorParameterValue("Para_ColorTint", invisColor)
                            currentCached:SetVectorParameterValue("Para_Color_1", invisColor)
                            currentCached:SetVectorParameterValue("Tint", invisColor)
                            currentCached:SetVectorParameterValue("Color", invisColor)
                            currentCached:SetVectorParameterValue("BaseColor", invisColor)
                            currentCached:SetVectorParameterValue("BodyColor", invisColor)
                            currentCached:SetVectorParameterValue("MainColor", invisColor)
                            currentCached:SetVectorParameterValue("DiffuseColor", invisColor)
                            currentCached:SetVectorParameterValue("EmissiveColor", invisColor)
                            currentCached:SetVectorParameterValue("CustomColor", invisColor)
                            currentCached:SetVectorParameterValue("OverlayColor", invisColor)
                            currentCached:SetVectorParameterValue("GlowColor", invisColor)
                            currentCached:SetVectorParameterValue("EdgeColor", invisColor)
                            currentCached:SetVectorParameterValue("LightColor", invisColor)
                            currentCached:SetVectorParameterValue("OutlineColor", invisColor)
                            currentCached:SetVectorParameterValue("ParaScaleOffset", scale)
                            currentCached:SetScalarParameterValue("Opacity", 0.7)
                            currentCached:SetScalarParameterValue("Alpha", 0.7)
                            currentCached:SetScalarParameterValue("GlowIntensity", 1.0)
                            currentCached:SetScalarParameterValue("Intensity", 1.0)
                        end)
                    end
                end
                
                pcall(function()
                    if comp.SetDrawIdeaOutline then
                        comp:SetDrawIdeaOutline(true)
                        if comp.OverrideIdeaOutlineColor then comp:OverrideIdeaOutlineColor(true, visColor) end
                        if comp.OverrideIdeaOutlineThickness then comp:OverrideIdeaOutlineThickness(true, 4) end
                    end
                end)
            end
        end
        markData.ColorV3Applied = true
    end)
end

local function UndoColorBodyV2(enemy, markData)
    pcall(function()
        if markData.ColorV3Applied then
            local meshes = GetAllSkeletalMeshes(enemy, markData)
            for meshIndex, comp in ipairs(meshes) do
                if Valid(comp) then
                    pcall(function()
                        comp.PrimitiveShadingStrategy = 0
                        comp.ShadingRate = 1
                    end)
                    
                    for i = 0, 10 do
                        local s, matInterface = pcall(function() return comp:GetMaterial(i) end)
                        if s and Valid(matInterface) then
                            local s2, baseMat = pcall(function() return matInterface:GetBaseMaterial() end)
                            if s2 and Valid(baseMat) then
                                baseMat.bDisableDepthTest = false
                                baseMat.BlendMode = 1
                            end
                        end
                    end
                    
                    local compKey = "MeshV3_" .. tostring(meshIndex)
                    if markData.MIDs_V3 and markData.MIDs_V3[compKey] then
                        for i, mid in pairs(markData.MIDs_V3[compKey]) do
                            if Valid(mid) then
                                pcall(function()
                                    local defC = {R=1, G=1, B=1, A=1, r=1, g=1, b=1, a=1}
                                    mid:SetVectorParameterValue("颜色", defC)
                                    mid:SetVectorParameterValue("Extra Light Color", defC)
                                    mid:SetVectorParameterValue("Para_Color", defC)
                                    mid:SetVectorParameterValue("Tint", defC)
                                    mid:SetVectorParameterValue("BaseColor", defC)
                                    mid:SetVectorParameterValue("Color", defC)
                                end)
                            end
                        end
                    end
                    
                    pcall(function()
                        if comp.SetDrawIdeaOutline then
                            comp:SetDrawIdeaOutline(false)
                        end
                    end)
                end
            end
            markData.ColorV3Applied = false
            markData.LastMeshCountV3 = 0
            if markData.MIDs_V3 then markData.MIDs_V3 = nil end
        end
    end)
end


local function CreateEnemyCounterWidget()
    if EnemyCounterWidget then
        if slua.isValid(EnemyCounterWidget) then
            return EnemyCounterWidget
        else
            EnemyCounterWidget = nil
        end
    end
    pcall(function()
        local btn = slua.loadUI(BTN_BP)
        if not btn or not slua.isValid(btn) then return end
        require("game_frontend_hud").AddToContainer(UIContainers.Top, btn, 10500)
        if btn.RichText_Content then
            btn.RichText_Content:SetText("BOT: 0 | REAL: 0")
            local fontInfo = btn.RichText_Content.Font
            if fontInfo then
                fontInfo.Size = 16
                btn.RichText_Content:SetFont(fontInfo)
            end
        end
        local WidgetLayoutLibrary = import("WidgetLayoutLibrary")
        local slot = WidgetLayoutLibrary.SlotAsCanvasSlot(btn)
        if slot then
            slot:SetAnchors(FAnchors(0.5, 0, 0.5, 0))
            slot:SetAlignment(FVector2D(0.5, 0))
            slot:SetPosition(FVector2D(0, 50))
            slot:SetSize(FVector2D(240, 40))
        end
        btn:SetWidgetVisibility(UEnums.ESlateVisibility.SelfHitTestInvisible)
        EnemyCounterWidget = btn
    end)
    return EnemyCounterWidget
end

local function DrawCounter()
    pcall(function()
        local player = GameplayData.GetPlayerCharacter()
        if not slua.isValid(player) then return end
        local widget = CreateEnemyCounterWidget()
        if not widget or not slua.isValid(widget) then return end
        local myTeam = player.TeamID or 0
        local botCount = 0
        local playerCount = 0
        for _, tPawn in pairs(Game:GetAllPlayerPawns() or {}) do
            if slua.isValid(tPawn)
            and tPawn ~= player
            and (tPawn.TeamID or 0) ~= myTeam
            and (tPawn.Health or 0) > 0 then
                local isBot = false
                pcall(function()
                    if CheckIsAI then
                        isBot = CheckIsAI(tPawn)
                    elseif Game.IsAI then
                        isBot = Game:IsAI(tPawn)
                    elseif tPawn.bIsAI ~= nil then
                        isBot = tPawn.bIsAI
                    elseif tPawn.IsAI ~= nil then
                        if type(tPawn.IsAI) == "function" then
                            isBot = tPawn:IsAI()
                        else
                            isBot = tPawn.IsAI
                        end
                    elseif tPawn.PlayerState then
                        local ps = tPawn.PlayerState
                        if ps.bIsABot ~= nil then
                            isBot = ps.bIsABot
                        elseif ps.bIsBot ~= nil then
                            isBot = ps.bIsBot
                        elseif ps.IsBot and type(ps.IsBot) == "function" then
                            isBot = ps:IsBot()
                        end
                    end
                end)
                if isBot then
                    playerCount = playerCount + 1
                else
                    botCount = botCount + 1
                end
            end
        end
        if widget.RichText_Content then
            widget.RichText_Content:SetText(string.format("BOT: %d | REAL: %d", botCount, playerCount))
        end
    end)
end


-- ========================================== 
-- Settings Menu For Turn On/Off All Features 
-- ========================================== 
function _G.InitModMenuTab()
    if _G.ModMenuInitialized then return end
    _G.ModMenuInitialized = true
    
    local SettingPageDefine = require("client.logic.NewSetting.SettingPageDefine")
    local SettingCatalog = require("client.logic.NewSetting.SettingCatalog")
    local AliasMap = require("client.slua.umg.NewSetting.Item.AliasMap")
    
    local LocUtil = _G.LocUtil
    if not LocUtil and package.loaded["client.common.LocUtil"] then
        LocUtil = require("client.common.LocUtil")
    end
    
    local FakeTextMap = {
        [999000] = "MOD MENU",
        [999001] = "ESP",
        [999002] = "AIMBOT",
        [999003] = "MAGIC BULLET",
        [999004] = "SDK MENU",
        [999005] = "SKINS MENU"
    }

    if LocUtil and not LocUtil._IsModMenuHooked_V2 then
        local hookFuncs = {"GetLocalizeResStr", "GetText", "GetTextByID", "GetLocalText", "GetLocalizeStr"}
        for _, funcName in ipairs(hookFuncs) do
            if LocUtil[funcName] then
                local old_func = LocUtil[funcName]
                LocUtil[funcName] = function(id)
                    if FakeTextMap[id] then
                        return FakeTextMap[id]
                    end
                    if type(id) == "string" and not tonumber(id) then
                        return id
                    end
                    if old_func then
                        return old_func(id)
                    end
                    return ""
                end
            end
        end
        LocUtil._IsModMenuHooked_V2 = true
    end

    if not SettingPageDefine.ZenXAHMADMenu then
        
            --==========================================
            -- Esp Menu
            --==========================================
        local StackESP = {
            {
            Key = "ModMenu_ESP1", UI = AliasMap.Switcher,
            Text = "ESP HP + Name",
            GetFunc = function() return
            _G.ZenXAHMADConfig.EspNameHP end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.EspNameHP = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_ESP2", UI = AliasMap.Switcher,
            Text = "ESP Distance",
            GetFunc = function() return
            _G.ZenXAHMADConfig.EspDistance end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.EspDistance = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_Counter", UI = AliasMap.Switcher,
            Text = "Enemy Counter",
            GetFunc = function() return
            _G.ZenXAHMADConfig.EspEnemyCounter
            end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.EspEnemyCounter = v
            SaveZenXAHMADConfig()
            return true end
            },
                        
            {
            Key = "ModMenu_ESP5", UI = AliasMap.Switcher,
            Text = "ESP Weapon",
            GetFunc = function() return
            _G.ZenXAHMADConfig.EspWeapon end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.EspWeapon = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_ESPBomb", UI = AliasMap.Switcher,
            Text = "ESP Bomb",
            GetFunc = function() return
            _G.ZenXAHMADConfig.EspBomMaster end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.EspBomMaster = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_ESPVehicle", UI = AliasMap.Switcher,
            Text = "ESP Vehicle",
            GetFunc = function() return
            _G.ZenXAHMADConfig.EspVehicle end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.EspVehicle = v
            SaveZenXAHMADConfig()
            return true end
            },
        }
        
            --==========================================
            -- Aimbot Menu (FULL WITH TOUCH AIM)
            --==========================================
        local StackAimbot = {
            {
            Key = "ModMenu_AT_Ex", UI = AliasMap.TitleSwitcher,
            Text = "▶ Enable Touch Aimbot",
            ExpandIndex = 0,
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchEnable end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchEnable = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            -- HIPFIRE
            {
            Key = "ModMenu_AT_Hip_Ex", UI = AliasMap.TitleSwitcher, Text = "   ▶ Aimbot",
            ExpandHandle = "ModMenu_AT_Ex",
            ExpandIndex = 0,
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchHipfire end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchHipfire = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Hip_IgKnock", UI = AliasMap.Switcher,
            Text = "Ignore Knocked Enemies",
            ExpandHandle = "ModMenu_AT_Hip_Ex",
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchHipIgKnock end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchHipIgKnock = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Hip_IgBot", UI = AliasMap.Switcher,
            Text = "Ignore Bots",
            ExpandHandle = "ModMenu_AT_Hip_Ex",
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchHipIgBot end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchHipIgBot = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Hip_Vis", UI = AliasMap.Switcher,
            Text = "Check Visibility (VisCheck)",
            ExpandHandle = "ModMenu_AT_Hip_Ex",
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchHipVisCheck end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchHipVisCheck = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Hip_Prio", UI = AliasMap.Slider,
            Text = "Priority (1:Crosshair 2:Distance 3:HP 4:HP%)",
            ExpandHandle = "ModMenu_AT_Hip_Ex",
            MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchHipPrio or 1 end,
            SetFunc = function(c,v)
            local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.ZenXAHMAD.CustomTextData.AimTouchHipPrio = val
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Hip_Bone", UI = AliasMap.Slider,
            Text = "Target Bone (1:Head 2:Chest 3:Stomach 4:Waist)",
            ExpandHandle = "ModMenu_AT_Hip_Ex",
            MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchHipBone or 1 end,
            SetFunc = function(c,v)
            local val = math.floor(v+0.5);
            if val < 1 then val = 1 end; if val > 4 then val = 4 end;
            _G.ZenXAHMAD.CustomTextData.AimTouchHipBone = val
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Hip_Cond", UI = AliasMap.Slider,
            Text = "Condition (1:Aim on Fire 2:Always Aim)",
            ExpandHandle = "ModMenu_AT_Hip_Ex",
            MinValue = 1, MaxValue = 2, min = 1, max = 2, Min = 1, Max = 2,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchHipCond or 1 end,
            SetFunc = function(c,v)
            local val = math.floor(v+0.5);
            if val < 1 then val = 1 end; if val > 2 then val = 2 end;
            _G.ZenXAHMAD.CustomTextData.AimTouchHipCond = val
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Hip_Spd", UI = AliasMap.Slider,
            Text = "Speed (1-100)",
            ExpandHandle = "ModMenu_AT_Hip_Ex",
            MinValue = 1, MaxValue = 100, min = 1, max = 100,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchHipSpeed or 50 end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchHipSpeed = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Hip_FOV", UI = AliasMap.Slider,
            Text = "FOV (1-100)",
            ExpandHandle = "ModMenu_AT_Hip_Ex",
            MinValue = 1, MaxValue = 100, min = 1, max = 100,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchHipFOV or 30 end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchHipFOV = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Hip_Dist", UI = AliasMap.Slider,
            Text = "Max Distance (1-500m)",
            ExpandHandle = "ModMenu_AT_Hip_Ex",
            MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return math.floor((_G.ZenXAHMAD.CustomTextData.AimTouchHipDist or 250) / 5) end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchHipDist = v * 5
            SaveZenXAHMADConfig()
            return true end
            },
            
            -- SCOPE ALL (REGULAR GUNS WHEN SCOPED)
            {
            Key = "ModMenu_AT_ScopeAll_Ex", UI = AliasMap.TitleSwitcher, Text = "   ▶ Scoped Aimbot",
            ExpandHandle = "ModMenu_AT_Ex",
            ExpandIndex = 0,
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchScopeAll end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchScopeAll = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_ScopeAll_IgKnock", UI = AliasMap.Switcher,
            Text = "Ignore Knocked Enemies",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchScopeIgKnock end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchScopeIgKnock = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_ScopeAll_IgBot", UI = AliasMap.Switcher,
            Text = "Ignore Bots",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchScopeIgBot end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchScopeIgBot = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_ScopeAll_Vis", UI = AliasMap.Switcher,
            Text = "Check Visibility (VisCheck)",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchScopeVisCheck end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchScopeVisCheck = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_ScopeAll_Prio", UI = AliasMap.Slider,
            Text = "Priority (1:Crosshair 2:Distance 3:HP 4:HP%)",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchScopePrio or 1 end,
            SetFunc = function(c,v)
            local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.ZenXAHMAD.CustomTextData.AimTouchScopePrio = val
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_ScopeAll_Bone", UI = AliasMap.Slider,
            Text = "Target Bone (1:Head 2:Chest 3:Stomach 4:Waist)",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchScopeBone or 2 end,
            SetFunc = function(c,v)
            local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.ZenXAHMAD.CustomTextData.AimTouchScopeBone = val
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_ScopeAll_Cond", UI = AliasMap.Slider,
            Text = "Condition (1:Aim on Fire 2:Always Aim)",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            MinValue = 1, MaxValue = 2, min = 1, max = 2, Min = 1, Max = 2,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchScopeCond or 1 end,
            SetFunc = function(c,v)
            local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 2 then val = 2 end; _G.ZenXAHMAD.CustomTextData.AimTouchScopeCond = val
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_ScopeAll_Spd", UI = AliasMap.Slider,
            Text = "Speed (1-100)",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            MinValue = 1, MaxValue = 100, min = 1, max = 100,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchScopeSpeed or 40 end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchScopeSpeed = v
            SaveZenXAHMADConfig()
            return true end
            },
            {
            Key = "ModMenu_AT_ScopeAll_FOV", UI = AliasMap.Slider,
            Text = "FOV Radius (1-100)",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            MinValue = 1, MaxValue = 100, min = 1, max = 100,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchScopeFOV or 20 end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchScopeFOV = v
            SaveZenXAHMADConfig()
            return true end
            },
            {
            Key = "ModMenu_AT_ScopeAll_Dist", UI = AliasMap.Slider,
            Text = "Max Distance (1-500m)",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return math.floor((_G.ZenXAHMAD.CustomTextData.AimTouchScopeDist or 300) / 5) end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchScopeDist = v * 5
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_ScopeAll_Pred", UI = AliasMap.Slider,
            Text = "Prediction for Moving Targets",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            MinValue = 0, MaxValue = 100, min = 0, max = 100,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchScopePred or 0 end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchScopePred = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_ScopeAll_Recoil", UI = AliasMap.Slider,
            Text = "Auto Recoil Compensation (set ~3%-4% for best effect)",
            ExpandHandle = "ModMenu_AT_ScopeAll_Ex",
            MinValue = 0, MaxValue = 50, min = 0, max = 50,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchScopeRecoil or 0 end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchScopeRecoil = v
            SaveZenXAHMADConfig()
            return true end
            },

            -- SCOPE SNIPER
            {
            Key = "ModMenu_AT_Sniper_Ex", UI = AliasMap.TitleSwitcher, Text = "   ▶ Scoped Aimbot (Snipers/DMR Rifles)",
            ExpandHandle = "ModMenu_AT_Ex",
            ExpandIndex = 0,
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchScopeSniper end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchScopeSniper = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Sniper_IgKnock", UI = AliasMap.Switcher,
            Text = "Ignore Knocked Enemies",
            ExpandHandle = "ModMenu_AT_Sniper_Ex",
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchSniperIgKnock end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchSniperIgKnock = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Sniper_IgBot", UI = AliasMap.Switcher,
            Text = "Ignore Bots",
            ExpandHandle = "ModMenu_AT_Sniper_Ex",
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchSniperIgBot end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchSniperIgBot = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Sniper_Vis", UI = AliasMap.Switcher,
            Text = "Check Visibility (VisCheck)",
            ExpandHandle = "ModMenu_AT_Sniper_Ex",
            GetFunc = function()
            return _G.ZenXAHMADConfig.AimTouchSniperVisCheck end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.AimTouchSniperVisCheck = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Sniper_Prio", UI = AliasMap.Slider,
            Text = "Priority (1:Crosshair 2:Distance 3:HP 4:HP%)",
            ExpandHandle = "ModMenu_AT_Sniper_Ex",
            MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchSniperPrio or 1 end,
            SetFunc = function(c,v)
            local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.ZenXAHMAD.CustomTextData.AimTouchSniperPrio = val
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Sniper_Bone", UI = AliasMap.Slider,
            Text = "Target Bone (1:Head 2:Chest 3:Stomach 4:Waist)",
            ExpandHandle = "ModMenu_AT_Sniper_Ex",
            MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchSniperBone or 1 end,
            SetFunc = function(c,v)
            local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.ZenXAHMAD.CustomTextData.AimTouchSniperBone = val
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Sniper_Cond", UI = AliasMap.Slider,
            Text = "Condition (1:Aim on Fire 2:Always Aim)",
            ExpandHandle = "ModMenu_AT_Sniper_Ex",
            MinValue = 1, MaxValue = 2, min = 1, max = 2, Min = 1, Max = 2,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchSniperCond or 2 end,
            SetFunc = function(c,v)
            local val = math.floor(v+0.5);
            if val < 1 then val = 1 end;
            if val > 2 then val = 2 end;
            _G.ZenXAHMAD.CustomTextData.AimTouchSniperCond = val
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Sniper_Spd", UI = AliasMap.Slider,
            Text = "Speed (1-100)",
            ExpandHandle = "ModMenu_AT_Sniper_Ex",
            MinValue = 1, MaxValue = 100, min = 1, max = 100,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchSniperSpeed or 30 end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchSniperSpeed = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Sniper_FOV", UI = AliasMap.Slider,
            Text = "FOV Radius (1-100)",
            ExpandHandle = "ModMenu_AT_Sniper_Ex",
            MinValue = 1, MaxValue = 100, min = 1, max = 100,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchSniperFOV or 20 end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchSniperFOV = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Sniper_Dist", UI = AliasMap.Slider,
            Text = "Max Distance (1-500m)",
            ExpandHandle = "ModMenu_AT_Sniper_Ex",
            MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return math.floor((_G.ZenXAHMAD.CustomTextData.AimTouchSniperDist or 400) / 5) end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchSniperDist = v * 5
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_AT_Sniper_Pred", UI = AliasMap.Slider,
            Text = "Prediction for Moving Targets",
            ExpandHandle = "ModMenu_AT_Sniper_Ex",
            MinValue = 0, MaxValue = 100, min = 0, max = 100,
            GetFunc = function()
            return _G.ZenXAHMAD.CustomTextData.AimTouchSniperPred or 0 end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.AimTouchSniperPred = v
            SaveZenXAHMADConfig()
            return true end
            }
        }
        
            --==========================================
            -- Magic Bullet Menu
            --==========================================
        local StackMagic = {
            {
            Key = "ModMenu_Magic", UI = AliasMap.Switcher,
            Text = "Enable Magic Bullet (Risk)",
            GetFunc = function() return
            _G.ZenXAHMADConfig.CustomMagicBullet end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.CustomMagicBullet = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_Magic_Head", UI = AliasMap.Slider,
            Text = "Head Hit-Box",
            MinValue = 0, MaxValue = 100, min = 0, max = 100,
            GetFunc = function() return
            math.floor(((_G.ZenXAHMAD.CustomTextData.MagicHead or 1.0) / 5.0) * 100 + 0.5)
            end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.MagicHead = (v / 100.0) * 5.0;
            _G.ZenXAHMADConfig.MagicHead = _G.ZenXAHMAD.CustomTextData.MagicHead;
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_Magic_Body", UI = AliasMap.Slider,
            Text = "Body Hit-Box",
            MinValue = 0, MaxValue = 100, min = 0, max = 100,
            GetFunc = function() return
            math.floor(((_G.ZenXAHMAD.CustomTextData.MagicBody or 1.0) / 5.0) * 100 + 0.5)
            end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.MagicBody = (v / 100.0) * 5.0;
            _G.ZenXAHMADConfig.MagicBody = _G.ZenXAHMAD.CustomTextData.MagicBody;
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_Magic_Legs", UI = AliasMap.Slider,
            Text = "Legs Hit-Box",
            MinValue = 0, MaxValue = 100, min = 0, max = 100,
            GetFunc = function() return
            math.floor(((_G.ZenXAHMAD.CustomTextData.MagicLegs or 1.0) / 5.0) * 100 + 0.5)
            end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.MagicLegs = (v / 100.0) * 5.0;
            _G.ZenXAHMADConfig.MagicLegs = _G.ZenXAHMAD.CustomTextData.MagicLegs;
            SaveZenXAHMADConfig()
            return true end
            },
        }
        
            --==========================================
            -- Sdk Menu
            --==========================================
        local StackGraphics = {
            {
            Key = "ModMenu_Ipad", UI = AliasMap.Switcher,
            Text = "IPad View",
            GetFunc = function() return
            _G.ZenXAHMADConfig.IpadView end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.IpadView = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            
            {
            Key = "ModMenu_IPadFov", UI = AliasMap.Slider,
            Text = "Custome IPad-View",
            MinValue = 90, MaxValue = 190, min = 90, max = 190,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.IPadFov or 120
            end,
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.IPadFov = v; _G.ZenXAHMADConfig.IPadFov = v;
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_BlackSky", UI = AliasMap.Switcher,
            Text = "Black Sky",
            GetFunc = function() return
            _G.ZenXAHMADConfig.BlackSky end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.BlackSky = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_Wallhack", UI = AliasMap.Switcher,
            Text = "Wallhack",
            GetFunc = function() return
            _G.ZenXAHMADConfig.WallHack
            end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.WallHack = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_NoRecoil", UI = AliasMap.Switcher,
            Text = "No Recoil & Shake",
            GetFunc = function() return
            _G.ZenXAHMADConfig.NoRecoil end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.NoRecoil = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_Crosshair", UI = AliasMap.Switcher,
            Text = "Small Crosshair",
            GetFunc = function() return
            _G.ZenXAHMADConfig.Crosshair end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.Crosshair = v
            SaveZenXAHMADConfig()
            return true end
            },
            
            {
            Key = "ModMenu_XHit", UI = AliasMap.Switcher,
            Text = "Big XHit",
            GetFunc = function() return
            _G.ZenXAHMADConfig.XHit end,
            SetFunc = function(c,v)
            _G.ZenXAHMADConfig.XHit = v
            SaveZenXAHMADConfig()
            return true end
            },
        }

        local StackSkin = {
            {
            Key = "ModMenu_ModSkin", UI = AliasMap.TitleSwitcher,
            Text = "▶ Mod Skin",
            ExpandIndex = 0,
            GetFunc = function() return
            _G.ZenXAHMADConfig.ModSkin end, SetFunc = function(c,v) _G.ZenXAHMADConfig.ModSkin = v return true end },
            
            {
            Key = "ModMenu_Skin_Suit", UI = AliasMap.Slider,
            Text = "Suits Skin", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 80,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinSuit or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinSuit = v; if _G.OutfitSkins and _G.OutfitSkins.Suit[v] then _G.OutfitMap.Suit = _G.OutfitSkins.Suit[v]
            end return true
            end
            },
            {
            Key = "ModMenu_Skin_Bag", UI = AliasMap.Slider,
            Text = "Bag Skin", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 15,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinBag or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinBag = v; if _G.OutfitSkins and _G.OutfitSkins.Bag[v] then _G.OutfitMap.Bag = _G.OutfitSkins.Bag[v]
            end return true
            end
            },
            {
            Key = "ModMenu_Skin_Helmet", UI = AliasMap.Slider,
            Text = "Helmet Skin", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 11,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinHelmet or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinHelmet = v; if _G.OutfitSkins and _G.OutfitSkins.Helmet[v] then _G.OutfitMap.Helmet = _G.OutfitSkins.Helmet[v]
            end return true
            end
            },

            {
            Key = "ModMenu_Skin_M416", UI = AliasMap.Slider,
            Text = "M416", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 8,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinM416 or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinM416 = v;
            if _G.skinIdMappings[101004] and _G.skinIdMappings[101004][v] then
            _G.WeaponSkinMap[101004] = _G.skinIdMappings[101004][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_AKM", UI = AliasMap.Slider,
            Text = "AKM", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 8,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinAKM or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinAKM = v;
            if _G.skinIdMappings[101001] and _G.skinIdMappings[101001][v] then
            _G.WeaponSkinMap[101001] = _G.skinIdMappings[101001][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_SCAR", UI = AliasMap.Slider,
            Text = "SCAR-L", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 8,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinSCAR or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinSCAR = v;
            if _G.skinIdMappings[101003] and _G.skinIdMappings[101003][v] then
            _G.WeaponSkinMap[101003] = _G.skinIdMappings[101003][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_M762", UI = AliasMap.Slider,
            Text = "M762", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 8,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinM762 or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinM762 = v;
            if _G.skinIdMappings[101008] and _G.skinIdMappings[101008][v] then
            _G.WeaponSkinMap[101008] = _G.skinIdMappings[101008][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_AUG", UI = AliasMap.Slider,
            Text = "AUG", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 7,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinAUG or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinAUG = v;
            if _G.skinIdMappings[101006] and _G.skinIdMappings[101006][v] then
            _G.WeaponSkinMap[101006] = _G.skinIdMappings[101006][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_UMP", UI = AliasMap.Slider,
            Text = "UMP45", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 5,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinUMP or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinUMP = v;
            if _G.skinIdMappings[102002] and _G.skinIdMappings[102002][v] then
            _G.WeaponSkinMap[102002] = _G.skinIdMappings[102002][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_UZI", UI = AliasMap.Slider,
            Text = "UZI", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 2,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinUZI or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinUZI = v;
            if _G.skinIdMappings[102001] and _G.skinIdMappings[102001][v] then
            _G.WeaponSkinMap[102001] = _G.skinIdMappings[102001][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_Groza", UI = AliasMap.Slider,
            Text = "Groza", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 2,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinGroza or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinGroza = v;
            if _G.skinIdMappings[101005] and _G.skinIdMappings[101005][v] then
            _G.WeaponSkinMap[101005] = _G.skinIdMappings[101005][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_S12K", UI = AliasMap.Slider,
            Text = "S12K", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 2,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinS12K or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinS12K = v;
            if _G.skinIdMappings[104003] and _G.skinIdMappings[104003][v] then
            _G.WeaponSkinMap[104003] = _G.skinIdMappings[104003][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_DBS", UI = AliasMap.Slider,
            Text = "DBS", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 3,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinDBS or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinDBS = v;
            if _G.skinIdMappings[104004] and _G.skinIdMappings[104004][v] then
            _G.WeaponSkinMap[104004] = _G.skinIdMappings[104004][v]
            end return true
            end
            },

            {
            Key = "ModMenu_Skin_Dacia", UI = AliasMap.Slider,
            Text = "Dacia Skin", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 90,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinDacia or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinDacia = v;
            if _G.VehicleSkins[1903001] and _G.VehicleSkins[1903001][v] then
            _G.VehicleSkinMap[1903001] = _G.VehicleSkins[1903001][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_UAZ", UI = AliasMap.Slider,
            Text = "UAZ Skin", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 90,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinUAZ or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinUAZ = v;
            if _G.VehicleSkins[1908001] and _G.VehicleSkins[1908001][v] then
            _G.VehicleSkinMap[1908001] = _G.VehicleSkins[1908001][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_Coupe", UI = AliasMap.Slider,
            Text = "Coupe Skin", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 70,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinCoupe or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinCoupe = v;
            if _G.VehicleSkins[1961001] and _G.VehicleSkins[1961001][v] then
            _G.VehicleSkinMap[1961001] = _G.VehicleSkins[1961001][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_Buggy", UI = AliasMap.Slider,
            Text = "Buggy Skin", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 50,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinBuggy or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinBuggy = v;
            if _G.VehicleSkins[1907001] and _G.VehicleSkins[1907001][v] then
            _G.VehicleSkinMap[1907001] = _G.VehicleSkins[1907001][v]
            end return true
            end
            },
            
            {
            Key = "ModMenu_Skin_Mirado", UI = AliasMap.Slider,
            Text = "Mirado Skin", ExpandHandle = "ModMenu_ModSkin", MinValue = 1, MaxValue = 27,
            GetFunc = function() return
            _G.ZenXAHMAD.CustomTextData.SkinMirado or 1
            end, 
            SetFunc = function(c,v)
            _G.ZenXAHMAD.CustomTextData.SkinMirado = v;
            if _G.VehicleSkins[1915001] and _G.VehicleSkins[1915001][v] then
            _G.VehicleSkinMap[1915001] = _G.VehicleSkins[1915001][v]
            end return true
            end
            }
        }
        
        SettingPageDefine.ZenXAHMADMenu = {
            Key = "ZenXAHMADMenu",
            Text = 999000,
            UIKey = "Setting_Page_Privacy",
            Category = {
                { Key = "Cat_ESP", Text = 999001, Stack = StackESP },
                { Key = "Cat_Aimbot", Text = 999002, Stack = StackAimbot },
                { Key = "Cat_Magic", Text = 999003, Stack = StackMagic },
                { Key = "Cat_Graphics", Text = 999004, Stack = StackGraphics },
                { Key = "Cat_Skin", Text = 999005, Stack = StackSkin }
            }
        }
        
        table.insert(SettingCatalog, 1, SettingPageDefine.ZenXAHMADMenu)
    end

    local UIManager = _G.UIManager
if UIManager and not UIManager._IsModMenuHooked then
    local old_ShowUI = UIManager.ShowUI
    UIManager.ShowUI = function(config, ...)
        local args = {...}
        local n = select('#', ...)
        if config and config.keyName then
            local lowerKeyName = string.lower(config.keyName)
            if string.find(lowerKeyName, "setting_main") and not string.find(lowerKeyName, "custom") then
                local catalog = args[1]
                if type(catalog) == "table" and catalog[1] and type(catalog[1]) == "table" and catalog[1].Key then
                    local hasModMenu = false
                    for _, page in ipairs(catalog) do
                        if type(page) == "table" and page.Key == "ZenXAHMADMenu" then
                            hasModMenu = true
                            break
                        end
                    end
                    if not hasModMenu then
                        table.insert(catalog, 1, SettingPageDefine.ZenXAHMADMenu)
                    end
                end
            end
        end
        local table_unpack = table.unpack or unpack
        return old_ShowUI(config, table_unpack(args, 1, n))
    end
    UIManager._IsModMenuHooked = true
    end
end

local function ShowModMenu()
    if _G.MenuAlreadyShown then return end
    pcall(function()
        local function open_telegram()
        import("KismetSystemLibrary").LaunchURL("https://t.me/ZenXAHMAD")
        end
        local Msg = require("client.slua.logic.common.logic_common_msg_box")
        if Msg and Msg.Show then
            Msg.Show(4, "ZenXAHMAD CHEATS LUA MOD", "Welcome to ZenXAHMAD CHEATS Paid Lua Mod\n\nEsp ★\nAimbot ★\nMagic Bullet ★\nSdk ★\nSkins ★\n\nMust Join Telegram",
            function() _G.InitModMenuTab(); end,
            function() open_telegram() end,
            "Ok", "Telegram")
            _G.MenuAlreadyShown = true
        end
    end)
end

-- ========================================== 
-- EXPIRED NOTIFICATION
-- ========================================== 
local function ShowExpiredNotification()
    pcall(function()
        local function open_telegram()
        import("KismetSystemLibrary").LaunchURL("https://t.me/ZenXAHMAD")
        end
        local Msg = require("client.slua.logic.common.logic_common_msg_box")
        if Msg and Msg.Show then
            Msg.Show(4, "MOD EXPIRED", "Your Mod has expired!\nPlease contact admin to renew.",
            function() open_telegram() end,
            function() end,
            "Telegram", "Ok")
        end
    end)
end

-- ========================================== 
-- AIMBOT TOUCH LOGIC FULL WORKING (FIXED)
-- ========================================== 
_G.GetEnemyTargetsFromActors = function(radius)
    local result = {}
    local player = GameplayData.GetPlayerCharacter()
    if not slua.isValid(player) then
        return result
    end
    local allCharacters = {}
    if GameplayData.GetAllPlayerCharacters then
        allCharacters = GameplayData.GetAllPlayerCharacters()
    elseif GameplayData.GameCharacters then
        for _, char in pairs(GameplayData.GameCharacters) do table.insert(allCharacters, char) end
    end
    local myTeam = player:GetTeamID()
    for _, actor in pairs(allCharacters) do
        if slua.isValid(actor) and actor ~= player and actor.GetTeamID and actor:IsAlive() then
            if actor:GetTeamID() ~= myTeam then
                local dist = player:GetDistanceTo(actor)
                if dist <= radius then
                    table.insert(result, actor)
                end
            end
        end
    end
    return result
end

_G.AimTouch = function()
    pcall(function()
        if not _G.ZenXAHMADConfig.AimTouchEnable then return end
        local player = GameplayData.GetPlayerCharacter()
        if not slua.isValid(player) then return end
        local pc = player:GetPlayerControllerSafety()
        if not slua.isValid(pc) then return end
        local isFiring = player.bIsWeaponFiring
        local isADS = player.bIsGunADS
        local weapon = player.WeaponManagerComponent and player.WeaponManagerComponent.CurrentWeaponReplicated
        if not weapon and type(player.GetCurrentShootWeapon) == "function" then
            weapon = player:GetCurrentShootWeapon()
        end
        
        -- CHECK SHOTGUN
        local isShotgun = false
        local isSniper = false
        local currentAmmo = 1
        if slua.isValid(weapon) then
            local wID = type(weapon.GetWeaponID) == "function" and weapon:GetWeaponID() or 0
            local wName = type(weapon.GetWeaponName) == "function" and weapon:GetWeaponName() or ""
            
            if (wID >= 1030000 and wID < 1040000) or wName:find("S686") or wName:find("S1897") or wName:find("S12") or wName:find("DBS") or wName:find("M1014") then 
                isShotgun = true 
            end
            
            if wName:find("Kar98") or wName:find("M24") or wName:find("AWM") or wName:find("Mosin") or wName:find("Win94") or wName:find("AMR") or wName:find("SKS") or wName:find("SLR") or wName:find("Mini") or wName:find("Mk14") or wName:find("QBU") or wName:find("Mk12") or wName:find("VSS") then
                isSniper = true
            end
            if type(weapon.GetCurrentAmmo) == "function" then
                currentAmmo = weapon:GetCurrentAmmo()
            elseif weapon.ShootWeaponComponent and type(weapon.ShootWeaponComponent.GetCurrentAmmo) == "function" then
                currentAmmo = weapon.ShootWeaponComponent:GetCurrentAmmo()
            elseif weapon.CurrentAmmo ~= nil then
                currentAmmo = weapon.CurrentAmmo
            end
        end

        if _G.ZenXAHMAD.IsAutoFiring then
            pcall(function()
                player.bIsWeaponFiring = false
                if type(player.SetIsWeaponFiring) == "function" then player:SetIsWeaponFiring(false) end
                if slua.isValid(pc) and type(pc.SetIsWeaponFiring) == "function" then pc:SetIsWeaponFiring(false) end
                local wepMgr = player.WeaponManagerComponent
                if slua.isValid(wepMgr) then wepMgr.bIsWeaponFiring = false end
            end)
            _G.ZenXAHMAD.IsAutoFiring = false
        end

        -- SHOTGUN HẾT ĐẠN NGƯNG AIM
        if isShotgun and currentAmmo <= 0 then
            return
        end

        local cond = 2
        local prioMode = 1
        local boneIdx = 1
        local speedVal = 50
        local fovVal = 30
        local maxDistMeters = 50
        local useVisCheck = false
        local igKnock = false
        local igBot = false
        local predVal = 0 
        local recoilCompVal = 0 

        -- ===== FIXED: SHOTGUN AIMBOT =====
        if isShotgun and _G.ZenXAHMADConfig.AimTouchSG then
            cond = _G.ZenXAHMAD.CustomTextData.AimTouchSGCond or 1
            if _G.ZenXAHMADConfig.AimTouchSGAutoFire then cond = 2 end
            if cond == 1 and not isFiring then return end
            prioMode = _G.ZenXAHMAD.CustomTextData.AimTouchSGPrio or 1
            boneIdx = _G.ZenXAHMAD.CustomTextData.AimTouchSGBone or 2
            speedVal = _G.ZenXAHMAD.CustomTextData.AimTouchSGSpeed or 80
            fovVal = _G.ZenXAHMAD.CustomTextData.AimTouchSGFOV or 40
            maxDistMeters = _G.ZenXAHMAD.CustomTextData.AimTouchSGDist or 30
            useVisCheck = _G.ZenXAHMADConfig.AimTouchSGVisCheck
            igKnock = _G.ZenXAHMADConfig.AimTouchSGIgKnock
            igBot = _G.ZenXAHMADConfig.AimTouchSGIgBot
        elseif isADS then
            if isSniper and _G.ZenXAHMADConfig.AimTouchScopeSniper then
                cond = _G.ZenXAHMAD.CustomTextData.AimTouchSniperCond or 2
                if cond == 1 and not isFiring then return end
                prioMode = _G.ZenXAHMAD.CustomTextData.AimTouchSniperPrio or 1
                boneIdx = _G.ZenXAHMAD.CustomTextData.AimTouchSniperBone or 1
                speedVal = _G.ZenXAHMAD.CustomTextData.AimTouchSniperSpeed or 30
                fovVal = _G.ZenXAHMAD.CustomTextData.AimTouchSniperFOV or 20
                maxDistMeters = _G.ZenXAHMAD.CustomTextData.AimTouchSniperDist or 400
                useVisCheck = _G.ZenXAHMADConfig.AimTouchSniperVisCheck
                igKnock = _G.ZenXAHMADConfig.AimTouchSniperIgKnock
                igBot = _G.ZenXAHMADConfig.AimTouchSniperIgBot
                predVal = _G.ZenXAHMAD.CustomTextData.AimTouchSniperPred or 0
            elseif _G.ZenXAHMADConfig.AimTouchScopeAll then
                cond = _G.ZenXAHMAD.CustomTextData.AimTouchScopeCond or 1
                if cond == 1 and not isFiring then return end
                prioMode = _G.ZenXAHMAD.CustomTextData.AimTouchScopePrio or 1
                boneIdx = _G.ZenXAHMAD.CustomTextData.AimTouchScopeBone or 2
                speedVal = _G.ZenXAHMAD.CustomTextData.AimTouchScopeSpeed or 40
                fovVal = _G.ZenXAHMAD.CustomTextData.AimTouchScopeFOV or 20
                maxDistMeters = _G.ZenXAHMAD.CustomTextData.AimTouchScopeDist or 300
                useVisCheck = _G.ZenXAHMADConfig.AimTouchScopeVisCheck
                igKnock = _G.ZenXAHMADConfig.AimTouchScopeIgKnock
                igBot = _G.ZenXAHMADConfig.AimTouchScopeIgBot
                predVal = _G.ZenXAHMAD.CustomTextData.AimTouchScopePred or 0 
                recoilCompVal = _G.ZenXAHMAD.CustomTextData.AimTouchScopeRecoil or 0
            else
                return
            end
        else
            if not _G.ZenXAHMADConfig.AimTouchHipfire then return end
            cond = _G.ZenXAHMAD.CustomTextData.AimTouchHipCond or 1
            if cond == 1 and not isFiring then return end 
            prioMode = _G.ZenXAHMAD.CustomTextData.AimTouchHipPrio or 1
            boneIdx = _G.ZenXAHMAD.CustomTextData.AimTouchHipBone or 1
            speedVal = _G.ZenXAHMAD.CustomTextData.AimTouchHipSpeed or 50
            fovVal = _G.ZenXAHMAD.CustomTextData.AimTouchHipFOV or 30
            maxDistMeters = _G.ZenXAHMAD.CustomTextData.AimTouchHipDist or 250
            useVisCheck = _G.ZenXAHMADConfig.AimTouchHipVisCheck
            igKnock = _G.ZenXAHMADConfig.AimTouchHipIgKnock
            igBot = _G.ZenXAHMADConfig.AimTouchHipIgBot
        end

        local currentMaxDist = maxDistMeters * 100
        local enemies = _G.GetEnemyTargetsFromActors(currentMaxDist)
        if not enemies or #enemies == 0 then return end
        local FVector2D = import("Vector2D")
        local UGameplayStatics = import("GameplayStatics")
        local KismetMathLibrary = import("KismetMathLibrary")
        local camManager = UGameplayStatics.GetPlayerCameraManager(pc, 0)
        if not slua.isValid(camManager) then return end
        local camLoc = camManager:GetCameraLocation()
        if not camLoc then return end
        local ui_util = require("client.common.ui_util")
        if not ui_util then return end
        local viewportSize = ui_util.GetViewportSize()
        if not viewportSize then return end
        local centerX = viewportSize.X * 0.5
        local centerY = viewportSize.Y * 0.5
        local FOV_RADIUS = (fovVal / 100.0) * (viewportSize.X / 2.0)
        local bestTarget = nil
        local bestScore = 99999999 
        local selBoneName = "head"
        if boneIdx == 1 then selBoneName = "head"
        elseif boneIdx == 2 then selBoneName = "spine_03"
        elseif boneIdx == 3 then selBoneName = "spine_01"
        elseif boneIdx == 4 then selBoneName = "pelvis" end
        
        for i, target in ipairs(enemies) do
            if not slua.isValid(target) then goto continue end
            pcall(function()
                if slua.isValid(target.Mesh) then
                    target.Mesh.MeshComponentUpdateFlag = 0
                end
            end)
            if igKnock and target.HealthStatus == 1 then goto continue end
            if igBot then
                local tIsBot = false
                if target.bIsAI == true or target.IsAI == true then tIsBot = true end
                local pState = target.PlayerState
                if slua.isValid(pState) and (pState.bIsABot or pState.bIsBot) then tIsBot = true end
                if tIsBot then goto continue end
            end
            if useVisCheck then
                local curTime = os.clock()
                local tId = type(target.GetUniqueID) == "function" and target:GetUniqueID() or tostring(target)
                _G.AimTouchVisCache = _G.AimTouchVisCache or {}
                if not _G.AimTouchVisCache[tId] or (curTime - _G.AimTouchVisCache[tId].time) > 0.2 then
                    local isHidden = true
                    pcall(function() if pc:LineOfSightTo(target) then isHidden = false end end)
                    _G.AimTouchVisCache[tId] = { hidden = isHidden, time = curTime }
                end
                if _G.AimTouchVisCache[tId].hidden then goto continue end
            end
            
            local tPos = target:GetBonePos(selBoneName, {X=0, Y=0, Z=0})
            if not tPos or (tPos.X == 0 and tPos.Y == 0 and tPos.Z == 0) then
                if type(target.GetSocketLocation) == "function" then
                    tPos = target:GetSocketLocation(selBoneName)
                end
            end
            if not tPos or (tPos.X == 0 and tPos.Y == 0 and tPos.Z == 0) then
                if type(target.K2_GetActorLocation) == "function" then
                    tPos = target:K2_GetActorLocation()
                    if tPos then
                        if boneIdx == 1 then tPos.Z = tPos.Z + 70
                        elseif boneIdx == 2 then tPos.Z = tPos.Z + 40
                        elseif boneIdx == 3 then tPos.Z = tPos.Z + 20 end
                    end
                end
            end
            if not tPos or (tPos.X == 0 and tPos.Y == 0 and tPos.Z == 0) then goto continue end
            local screen = FVector2D()
            local success = pc:ProjectWorldLocationToScreen(tPos, screen, false)
            if not success or screen.X <= 0 or screen.Y <= 0 then goto continue end
            local dx = screen.X - centerX
            local dy = screen.Y - centerY
            local distScreen = math.sqrt(dx*dx + dy*dy)
            if distScreen > FOV_RADIUS then goto continue end
            local currentScore = distScreen
            if prioMode == 2 then currentScore = player:GetDistanceTo(target)
            elseif prioMode == 3 then currentScore = target.Health or 100
            elseif prioMode == 4 then 
                local hp = target.Health or 100
                local maxhp = target.HealthMax or 100
                if maxhp <= 0 then maxhp = 100 end
                currentScore = hp / maxhp
            end
            if currentScore < bestScore then
                bestScore = currentScore
                bestTarget = target
            end
            ::continue::
        end
        
        if not slua.isValid(bestTarget) then return end
        local finalBonePos = bestTarget:GetBonePos(selBoneName, {X=0, Y=0, Z=0})
        if not finalBonePos or (finalBonePos.X == 0 and finalBonePos.Y == 0 and finalBonePos.Z == 0) then
            if type(bestTarget.GetSocketLocation) == "function" then
                finalBonePos = bestTarget:GetSocketLocation(selBoneName)
            end
        end
        if not finalBonePos or (finalBonePos.X == 0 and finalBonePos.Y == 0 and finalBonePos.Z == 0) then
            if type(bestTarget.K2_GetActorLocation) == "function" then
                finalBonePos = bestTarget:K2_GetActorLocation()
                if finalBonePos then
                    if boneIdx == 1 then finalBonePos.Z = finalBonePos.Z + 70
                    elseif boneIdx == 2 then finalBonePos.Z = finalBonePos.Z + 40
                    elseif boneIdx == 3 then finalBonePos.Z = finalBonePos.Z + 20 end
                end
            end
        end
        if not finalBonePos or (finalBonePos.X == 0 and finalBonePos.Y == 0 and finalBonePos.Z == 0) then return end
        
        if predVal > 0 then
            pcall(function()
                local tVelocity = nil
                if type(bestTarget.GetVelocity) == "function" then
                    tVelocity = bestTarget:GetVelocity()
                end
                if tVelocity and (tVelocity.X ~= 0 or tVelocity.Y ~= 0) then
                    local distToEnemy = player:GetDistanceTo(bestTarget) / 100.0
                    local ToF = (distToEnemy / 800.0) * (predVal / 50.0)
                    finalBonePos.X = finalBonePos.X + (tVelocity.X * ToF)
                    finalBonePos.Y = finalBonePos.Y + (tVelocity.Y * ToF)
                end
            end)
        end
        
        local rot = KismetMathLibrary.FindLookAtRotation(camLoc, finalBonePos)
        if not rot then return end
        local currentRot = pc:GetControlRotation()
        if not currentRot then return end
        local deltaYaw = rot.Yaw - currentRot.Yaw
        local deltaPitch = rot.Pitch - currentRot.Pitch
        
        if isADS then
            local camRot = nil
            if type(camManager.GetCameraRotation) == "function" then
                camRot = camManager:GetCameraRotation()
            end
            if camRot then
                deltaYaw = deltaYaw - (camRot.Yaw - currentRot.Yaw)
                deltaPitch = deltaPitch - (camRot.Pitch - currentRot.Pitch)
            end
        end
        
        if deltaYaw > 180 then deltaYaw = deltaYaw - 360 end
        if deltaYaw < -180 then deltaYaw = deltaYaw + 360 end
        if deltaPitch > 180 then deltaPitch = deltaPitch - 360 end
        if deltaPitch < -180 then deltaPitch = deltaPitch + 360 end
        
        local smoothFactor = 0.0
        if speedVal >= 100 then
            smoothFactor = 1.0
        else
            smoothFactor = (speedVal / 100.0) * 0.3
            if smoothFactor < 0.01 then smoothFactor = 0.01 end
        end
        
        local finalPitch = currentRot.Pitch + (deltaPitch * smoothFactor)
        local finalYaw = currentRot.Yaw + (deltaYaw * smoothFactor)
        
        if recoilCompVal > 0 and isFiring then
            local pullDownForce = (recoilCompVal / 50.0) * 1.5
            finalPitch = finalPitch - pullDownForce
        end
        
        local finalRot = { Pitch = finalPitch, Yaw = finalYaw, Roll = 0 }
        pc:SetControlRotation(finalRot, "AimTouch")
        
        -- ===== FIXED: SHOTGUN AUTO FIRE =====
        if isShotgun and _G.ZenXAHMADConfig.AimTouchSGAutoFire then
            pcall(function()
                local distToTarget = player:GetDistanceTo(bestTarget) / 100
                if distToTarget <= maxDistMeters then
                    player.bIsWeaponFiring = true
                    if type(player.SetIsWeaponFiring) == "function" then player:SetIsWeaponFiring(true) end
                    if slua.isValid(pc) and type(pc.SetIsWeaponFiring) == "function" then pc:SetIsWeaponFiring(true) end
                    local wepMgr = player.WeaponManagerComponent
                    if slua.isValid(wepMgr) then wepMgr.bIsWeaponFiring = true end
                    
                    local currentWep = player:GetCurrentWeapon()
                    if slua.isValid(currentWep) and type(currentWep.StartFire) == "function" then 
                        currentWep:StartFire() 
                    end
                    _G.ZenXAHMAD.IsAutoFiring = true
                end
            end)
        end
    end)
end

-- ========================================== 
-- MAIN LOOP
-- ========================================== 
local function MainLoop()
    if isExpired then
        if not _G.ExpiredNotified then
            ShowExpiredNotification()
            _G.ExpiredNotified = true
        end
        return
    end

if _G.ZenXAHMAD.CustomTextData == nil then 
_G.ZenXAHMAD.CustomTextData = {
OuterSpeed = 10,
InnerSpeed = 10,
HRecoil = 0.3,
VRecoil = 0.3,
MagicHead = 1.0,
MagicBody = 1.0,
MagicLegs = 1.0,
IpadViewFOV = 120,
AimTouchHipPrio = 1,
AimTouchHipBone = 1,
AimTouchHipCond = 1,
AimTouchHipSpeed = 50,
AimTouchHipFOV = 30,
AimTouchHipDist = 250,
AimTouchSGPrio = 1,
AimTouchSGBone = 2,
AimTouchSGCond = 1,
AimTouchSGSpeed = 80,
AimTouchSGFOV = 40,
AimTouchSGDist = 30,
AimTouchScopePrio = 1,
AimTouchScopeBone = 2,
AimTouchScopeCond = 1,
AimTouchScopeSpeed = 40,
AimTouchScopeFOV = 20,
AimTouchScopeDist = 300,
AimTouchSniperPrio = 1,
AimTouchSniperBone = 1,
AimTouchSniperCond = 2,
AimTouchSniperSpeed = 30,
AimTouchSniperFOV = 20,
AimTouchSniperDist = 400
}
end
-- ========================================== 
-- Credit Text In Game + Lobby ✓
-- ========================================== 
local o_UpdateQuality = Lobby_Main_Wifi_UIBP.__inner_impl.UpdateQuality
    Lobby_Main_Wifi_UIBP.__inner_impl.UpdateQuality = function(self)
    self.UIRoot.WidgetSwitcher_Quality:SetActiveWidgetIndex(0)
    self.UIRoot.TextBlock_High:SetText("FREE FILE FOR 3DAYS")
    self.UIRoot.TextBlock_High:SetColorAndOpacity(FSlateColor(FLinearColor(1, 0.85, 0.8, 1)))
end

local InGameUITools
local o_UpdateArtQualityUI = IngamePhoneStateUI.__inner_impl.UpdateArtQualityUI
    IngamePhoneStateUI.__inner_impl.UpdateArtQualityUI = function(self, _, _)
    self.UIRoot.TextBlock_quality:SetText("FREE FILE FOR 3DAYS")
    pcall(function()
        if not InGameUITools then
            InGameUITools = require("GameLua.Mod.BaseMod.Common.UI.InGameUITools")
        end
        local Main = InGameUITools.GetMainControlBaseUI()
        if Main then
            Main.TextBlock_BID:SetText("ZenXAHMAD CHEATS LUA TRAIL")
            Main.TextBlock_BID:SetColorAndOpacity(FSlateColor(FLinearColor(1, 0.75, 0.8, 1)))
            Main.TextBlock_Hour:SetWidgetVisibility(UEnums.ESlateVisibility.Collapsed)
        end
    end)
end

local o_OnInitialize = IngamePhoneStateUI.__inner_impl.OnInitialize
    IngamePhoneStateUI.__inner_impl.OnInitialize = function(self)
    o_OnInitialize(self)
    if self.UIRoot.TextBlock_quality then
        self.UIRoot.TextBlock_quality:SetColorAndOpacity(FSlateColor(FLinearColor(1, 0.6, 0.2, 1)))
    end
end
    
    local realCount = 0
    local aiCount = 0
    
    -- Update Magic Bullet values from config
    mHead_Global = _G.ZenXAHMADConfig.MagicHead or 1.0
    mBody_Global = _G.ZenXAHMADConfig.MagicBody or 1.0
    mLegs_Global = _G.ZenXAHMADConfig.MagicLegs or 1.0
    runInject_Global = _G.ZenXAHMADConfig.CustomMagicBullet or false
    
    local currentMagicHash = "M_"..tostring(mHead_Global).."_"..tostring(mBody_Global).."_"..tostring(mLegs_Global)
    if _G.ZenXAHMAD.LastMagicConfigHash ~= currentMagicHash then
        _G.ZenXAHMAD.LastMagicConfigHash = currentMagicHash
    end
    
    local okData, GameplayData = pcall(require, "GameLua.GameCore.Data.GameplayData")
    if not okData or not GameplayData then return end
    local pc = GameplayData.GetPlayerController()
    local localPlayer = nil
    if Valid(pc) then localPlayer = pc:GetPlayerCharacterSafety() end
    
    if not Valid(localPlayer) then
        for markId, _ in pairs(_G.ZenXAHMAD.TrackedMarks) do SafeRemoveMark(markId) end
        _G.ZenXAHMAD.TrackedMarks = {}
        _G.ZenXAHMAD.EnemyMarks = {}
        return
    end
    
    local Cached_MyHUD = pc and pc.MyHUD or nil
    
    InitializeNativeESP()
    _G.InitModMenuTab();
    ShowModMenu()
    
        -- IPAD VIEW
    if _G.ZenXAHMADConfig.IpadView then
            pcall(function()
                local uTPPCam = localPlayer.ThirdPersonCameraComponent
                if Valid(uTPPCam) and not localPlayer.bIsWeaponAiming then
                    local fov = _G.ZenXAHMAD.CustomTextData.IPadFov or 120
                        if uTPPCam.FieldOfView ~= fov then
                   uTPPCam.FieldOfView = fov
                end
            end
        end)
    else
        pcall(function()
            local uTPPCam = localPlayer.ThirdPersonCameraComponent
            if Valid(uTPPCam) and not localPlayer.bIsWeaponAiming then
                if uTPPCam.FieldOfView ~= 90 then
                    uTPPCam.FieldOfView = 90
                end
            end
        end)
    end
    
    -- ===== FIXED: TOUCH AIM CALL =====
    if _G.ZenXAHMADConfig.AimTouchEnable then
        _G.AimTouch()
    end
    
    -- WEAPON MODS
    pcall(function()
        local weapon = nil
        local weaponManager = localPlayer.WeaponManagerComponent
    	local CurrentWeaponReplicated = weaponManager.CurrentWeaponReplicated;
    
        if Valid(weaponManager) and type(weaponManager.GetCurrentWeapon) == "function" then
            weapon = weaponManager:GetCurrentWeapon()
        end
        if not Valid(weapon) then
            if type(localPlayer.GetCurrentShootWeapon) == "function" then weapon = localPlayer:GetCurrentShootWeapon() end
        end
        if Valid(weapon) then
            local entities = {}
            if Valid(weapon.ShootWeaponEntity_GEN_VARIABLE) then table.insert(entities, weapon.ShootWeaponEntity_GEN_VARIABLE) end
            if Valid(weapon.ShootWeaponEntity) then table.insert(entities, weapon.ShootWeaponEntity) end
            if Valid(weapon.ShootWeaponComponent) and Valid(weapon.ShootWeaponComponent.ShootWeaponEntityComponent) then
                table.insert(entities, weapon.ShootWeaponComponent.ShootWeaponEntityComponent)
            end
            for _, entity in ipairs(entities) do
                local anyModOn = _G.ZenXAHMADConfig.NoRecoil or _G.ZenXAHMADConfig.Crosshair or _G.ZenXAHMADConfig.XHit
                if anyModOn then
                    if not entity.OriginalStatsCached then
                        entity.OriginalStatsCached = {
                            GameDeviationFactor = entity.GameDeviationFactor,
                            ExtraHitPerformScale = entity.ExtraHitPerformScale,
                            RecoilKickADS = entity.RecoilKickADS,
                            AnimationKick = entity.AnimationKick
                        }
                    end
                    
                    if _G.ZenXAHMADConfig.NoRecoil then
                        entity.RecoilKickADS = 0.0
                        entity.AnimationKick = 0.0
                    end
                    
                    if _G.ZenXAHMADConfig.Crosshair then
                        entity.GameDeviationFactor = 0.4
                    end
                    
                    if _G.ZenXAHMADConfig.XHit then
                        entity.ExtraHitPerformScale = 50.0
                    end
                    
                    entity.ZenXAHMADWeaponModsActive = true
                elseif entity.ZenXAHMADWeaponModsActive then
                    if entity.OriginalStatsCached then
                        local orig = entity.OriginalStatsCached
                        entity.GameDeviationFactor = orig.GameDeviationFactor
                        entity.ExtraHitPerformScale = orig.ExtraHitPerformScale
                        entity.RecoilKickADS = orig.RecoilKickADS
                        entity.AnimationKick = orig.AnimationKick
                    end
                    entity.ZenXAHMADWeaponModsActive = false
                end
            end
        end
    end)
    
    
    -- ========================================================
    -- FULL SKIN MOD LUA ACTIVE CODE
    -- ========================================================
    if _G.ZenXAHMADConfig.ModSkin then
        if not _G.TDSkinLoopStarted then
            if _G.InitializeSkinModSystem then _G.InitializeSkinModSystem() end
            if _G.ForceRefreshSkinMaps then _G.ForceRefreshSkinMaps() end
            _G.TDSkinLoopStarted = true
        end
        _G.ZenXAHMAD.SkinWasApplied = true
        local curTime = os.clock()
        if not _G.LastSkinUpdateTime or (curTime - _G.LastSkinUpdateTime) > 1.5 then
            _G.LastSkinUpdateTime = curTime
            pcall(function()
                local isAlive = type(localPlayer.IsAlive) == "function" and localPlayer:IsAlive() or true
                if isAlive then
                    if _G.ReadLiveConfig then _G.ReadLiveConfig() end
                    if not _G.KillInfoCounterHacked and _G.ForceEnableKillCounterUI then _G.ForceEnableKillCounterUI() end
                    if _G.equip_character_avatar then _G.equip_character_avatar(localPlayer) end
                    if _G.ApplyWeaponSkins then _G.ApplyWeaponSkins(localPlayer) end
                    if _G.ApplyVehicleSkins then _G.ApplyVehicleSkins(localPlayer) end
                    if _G.HandlePetLogic then _G.HandlePetLogic() end
                    if _G.DeadBox_TemperRequest and _G.NeedCheckDeadBoxTimer > 0 then _G.DeadBox_TemperRequest(pc) end
                end
            end)
        end
    else
        if _G.ZenXAHMAD.SkinWasApplied then
            _G.OutfitMap = {}
            _G.WeaponSkinMap = {}
            _G.VehicleSkinMap = {}
            pcall(function()
                local WeaponManager = localPlayer:GetWeaponManager()
                if Valid(WeaponManager) then
                    for slot = 1, 3 do
                        local Weapon = WeaponManager:GetInventoryWeaponByPropSlot(slot)
                        if Valid(Weapon) and Valid(Weapon.synData) then
                            local WeaponID = Weapon:GetWeaponID()
                            local SkinData = Weapon.synData:Get(7)
                            if SkinData and SkinData.defineID then
                                SkinData.defineID.TypeSpecificID = WeaponID
                                Weapon.synData:Set(7, SkinData)
                                if Weapon.SetWeaponAvatarID then pcall(function() Weapon:SetWeaponAvatarID(WeaponID) end) end
                                if Weapon.DelayHandleAvatarMeshChanged then pcall(function() Weapon:DelayHandleAvatarMeshChanged() end) end
                            end
                        end
                    end
                end
                
                local Vehicle = localPlayer:GetCurrentVehicle()
                if Valid(Vehicle) then
                    local VehicleAvatar = Vehicle.VehicleAvatar or Vehicle.VehicleAvatarComponent_BP or Vehicle:GetAvatarComponent()
                    if Valid(VehicleAvatar) and type(VehicleAvatar.GetDefaultAvatarID) == "function" then
                        local defId = VehicleAvatar:GetDefaultAvatarID()
                        if VehicleAvatar.ChangeItemAvatar then VehicleAvatar:ChangeItemAvatar(defId, true) end
                    end
                end
                
                if localPlayer.AvatarComponent2 and type(localPlayer.AvatarComponent2.OnRep_BodySlotStateChanged) == "function" then
                    localPlayer.AvatarComponent2:OnRep_BodySlotStateChanged()
                end
            end)
            _G.ZenXAHMAD.SkinWasApplied = false
        end
        _G.TDSkinLoopStarted = false
    end
    
    -- GRAPHICS MODS
    pcall(function()
        local lsg = require("client.slua.logic.setting.logic_setting_graphics")
        local gi = lsg.GetGameInstance()
        if gi then
            if _G.ZenXAHMADConfig.BlackSky and not _G.ZenXAHMAD.PrevGraphicsState.BlackSky then
                gi:ExecuteCMD("r.CylinderMaxDrawHeight", "9999")
                _G.ZenXAHMAD.PrevGraphicsState.BlackSky = true
            elseif not _G.ZenXAHMADConfig.BlackSky and _G.ZenXAHMAD.PrevGraphicsState.BlackSky then
                gi:ExecuteCMD("r.CylinderMaxDrawHeight", "0000")
                _G.ZenXAHMAD.PrevGraphicsState.BlackSky = false
            end
        end
    end)
    
    -- ESP MAIN
    local allCharacters = {}
    if GameplayData.GetAllPlayerCharacters then allCharacters = GameplayData.GetAllPlayerCharacters()
    elseif GameplayData.GameCharacters then for _, char in pairs(GameplayData.GameCharacters) do table.insert(allCharacters, char) end end
    
    local currentValidKeys = {}
    for _, enemy in pairs(allCharacters) do
        if Valid(enemy) and enemy ~= localPlayer then
            currentValidKeys[GetSafeEnemyKey(enemy)] = true
        end
    end
    
    for key, data in pairs(_G.ZenXAHMAD.EnemyMarks) do
        if not currentValidKeys[key] then
            SafeRemoveMark(data.radarMark)
            SafeRemoveMark(data.hpMark)
            SafeRemoveMark(data.distMark)
            data.enemy = nil
            _G.ZenXAHMAD.EnemyMarks[key] = nil
        end
    end
    
    for _, enemy in pairs(allCharacters) do
        if Valid(enemy) and enemy ~= localPlayer and enemy.TeamID ~= localPlayer.TeamID then
            local bIsReallyDead = false
            pcall(function()
                if type(enemy.IsDead) == "function" then bIsReallyDead = enemy:IsDead()
                elseif enemy.bIsDead ~= nil then bIsReallyDead = enemy.bIsDead end
                if enemy.HealthStatus ~= nil and enemy.HealthStatus == 2 then bIsReallyDead = true end
            end)
            
            local eKey = GetSafeEnemyKey(enemy)
            _G.ZenXAHMAD.EnemyMarks[eKey] = _G.ZenXAHMAD.EnemyMarks[eKey] or { enemy = enemy }
            local markData = _G.ZenXAHMAD.EnemyMarks[eKey]
            markData.enemy = enemy
            
            if not bIsReallyDead then
                local aLoc = nil
                pcall(function() if type(enemy.K2_GetActorLocation) == "function" then aLoc = enemy:K2_GetActorLocation() end end)
                
                local isBot = markData.AK_IS_BOT or false
                
                -- MAGIC BULLET
                if _G.ZenXAHMADConfig.CustomMagicBullet then
                    ApplyMagicBullet(enemy, markData)
                end
                
                if _G.AimTouchVisCache and _G.AimTouchVisCache[key] then
                    _G.AimTouchVisCache[key] = nil
                end
                
                if _G.ZenXAHMADConfig.EspEnemyCounter then
                pcall(DrawCounter)
                end
            
                if _G.ZenXAHMADConfig.WallHack then
                    ApplyColorBodyV2(enemy, markData)
                else
                    UndoColorBodyV2(enemy, markData)
                end
                
                local distM = 0
                pcall(function() distM = localPlayer:GetDistanceTo(enemy) / 100 end)
                
                -- ESP TYPE 1 (HP + Name)
                if _G.ZenXAHMADConfig.EspNameHP then
                    if markData.hpMark == nil then markData.hpMark = SafeAddMark(1006, FVector(0,0,0), 0, "", 4, enemy) end
                    if markData.distMark == nil then markData.distMark = SafeAddMark(9999, FVector(0,0,0), 0, "", 4, enemy) end
                else
                    if markData.hpMark then SafeRemoveMark(markData.hpMark); markData.hpMark = nil end
                    if markData.distMark then SafeRemoveMark(markData.distMark); markData.distMark = nil end
                end
                
                -- ESP TYPE 2 (Distance)
                if _G.ZenXAHMADConfig.EspDistance then
                    pcall(function()
                        local hud = Cached_MyHUD
                        if Valid(hud) and hud.AddDebugText and distM <= 400 then
                            local dynamicScale = math.max(0.55, 0.95 - (distM / 400))
                            hud:AddDebugText(string.format("[%dm]", math.floor(distM)), enemy, 0.06, {X=0, Y=115, Z=20}, {X=0, Y=115, Z=20}, C_BLUE_TEXT, true, false, true, nil, dynamicScale * 1.5, true)
                        end
                    end)
                end
                
                -- ESP TYPE 5 (Weapon)
                if _G.ZenXAHMADConfig.EspWeapon then
                    pcall(function()
                        local hud = Cached_MyHUD
                        if Valid(hud) then
                            if distM <= 600 then
                            if isBot then aiCount = aiCount + 1 
                            else realCount = realCount + 1
                            end
                            end
                            local stateText = ""
                            local eWeapon = nil
                            if enemy.CurrentWeapon then eWeapon = enemy.CurrentWeapon
                            elseif type(enemy.GetCurrentWeapon) == "function" then eWeapon = enemy:GetCurrentWeapon() end
                            local weaponName = "Fist"
                            if Valid(eWeapon) then if type(eWeapon.GetWeaponName) == "function" then weaponName = eWeapon:GetWeaponName() end end
                            stateText = weaponName
                            if stateText ~= "" then
                                local textColor = isBot and C_CYAN or C_YELLOW
                                local dynamicScale = math.max(0.5, 0.8 - (distM / 400))
                                hud:AddDebugText(stateText, enemy, 0.06, {X=0, Y=0, Z=100}, {X=0, Y=0, Z=100}, textColor, true, false, true, nil, dynamicScale, true)
                            end
                        end
                    end)
                end

                -- ESP BOMB
                if _G.ZenXAHMADConfig.EspBomMaster then
                    pcall(function()
                        local hud = Cached_MyHUD
                        if Valid(hud) then
                            if not _G.CachedGameplayStatics then _G.CachedGameplayStatics = import("GameplayStatics") end
                            if not _G.CachedActorClass_ForBomb then _G.CachedActorClass_ForBomb = import("Actor") end
                            if not _G.CachedProjArray then _G.CachedProjArray = slua.Array(UEnums.EPropertyClass.Object, _G.CachedActorClass_ForBomb) end
                            local ui_util = require("client.common.ui_util")
                            local gameInstance = ui_util and ui_util.GetGameInstance()
                            if gameInstance and _G.CachedGameplayStatics then
                                local curTime = os.clock()
                                if not _G.LastBombScanTime or (curTime - _G.LastBombScanTime) > 0.5 then
                                    _G.LastBombScanTime = curTime
                                    local allActors = _G.CachedGameplayStatics.GetAllActorsOfClass(gameInstance, _G.CachedActorClass_ForBomb, _G.CachedProjArray)
                                    local activeBombs = {}
                                    if allActors then
                                        for _, actor in pairs(allActors) do
                                            if slua.isValid(actor) and not actor.bHidden then
                                                local nameLower = string.lower(tostring(actor))
                                                if string.find(nameLower, "grenade") or string.find(nameLower, "projectile") or string.find(nameLower, "thrown") then
                                                    table.insert(activeBombs, actor)
                                                end
                                            end
                                        end
                                    end
                                    _G.CachedActiveBombs = activeBombs
                                end
                                if _G.CachedActiveBombs then
                                    for _, bomb in ipairs(_G.CachedActiveBombs) do
                                        if slua.isValid(bomb) then
                                            local distBomb = 0
                                            pcall(function() distBomb = localPlayer:GetDistanceTo(bomb) / 100 end)
                                            if distBomb > 0 and distBomb <= 150 then
                                                local dynamicScale = math.max(0.6, 1.1 - (distBomb / 150))
                                                hud:AddDebugText("● BOMB", bomb, 0.06, {X=0, Y=0, Z=25}, {X=0, Y=0, Z=25}, C_RED, true, false, true, nil, dynamicScale, true)
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end)
                end
                
                
                -- ESP VEHICLE
                if _G.ZenXAHMADConfig.EspVehicle then
                    pcall(function()
                        local hud = Cached_MyHUD
                        if Valid(hud) then
                            if not _G.CachedGameplayStatics then _G.CachedGameplayStatics = import("GameplayStatics") end
                            if not _G.CachedActorClass_ForVehicle then _G.CachedActorClass_ForVehicle = import("STExtraVehicleBase") end
                            if not _G.CachedVehicleArray then _G.CachedVehicleArray = slua.Array(UEnums.EPropertyClass.Object, _G.CachedActorClass_ForVehicle) end
                            local ui_util = require("client.common.ui_util")
                            local gameInstance = ui_util and ui_util.GetGameInstance()
                            if gameInstance and _G.CachedGameplayStatics then
                                local curTime = os.clock()
                                if not _G.LastVehicleScanTime or (curTime - _G.LastVehicleScanTime) > 1.0 then
                                    _G.LastVehicleScanTime = curTime
                                    local allVehicles = _G.CachedGameplayStatics.GetAllActorsOfClass(gameInstance, _G.CachedActorClass_ForVehicle, _G.CachedVehicleArray)
                                    local activeVehicles = {}
                                    if allVehicles then
                                        for _, veh in pairs(allVehicles) do
                                            if slua.isValid(veh) and not veh.bHidden then
                                                local vehName = "Vehicle"
                                                pcall(function() if type(veh.GetVehicleName) == "function" then vehName = veh:GetVehicleName() elseif veh.VehicleName then vehName = veh.VehicleName end end)
                                                local nameLower = string.lower(tostring(vehName))
                                                local displayName = "Vehicle"
                                                if string.find(nameLower, "uaz") then displayName = "UAZ"
                                                elseif string.find(nameLower, "dacia") then displayName = "Dacia"
                                                elseif string.find(nameLower, "buggy") then displayName = "Buggy"
                                                elseif string.find(nameLower, "mirado") then displayName = "Mirado"
                                                elseif string.find(nameLower, "bike") or string.find(nameLower, "motor") then displayName = "Motor"
                                                elseif string.find(nameLower, "coupe") then displayName = "Coupe"
                                                else displayName = "Vehicle" end
                                                table.insert(activeVehicles, {act = veh, name = displayName})
                                            end
                                        end
                                    end
                                    _G.CachedVehicles = activeVehicles
                                end
                                if _G.CachedVehicles then
                                    for _, item in ipairs(_G.CachedVehicles) do
                                        local veh = item.act
                                        if slua.isValid(veh) and not veh.bHidden then
                                            local distVeh = 0
                                            pcall(function() distVeh = localPlayer:GetDistanceTo(veh) / 100 end)
                                            if distVeh > 0 and distVeh <= 300 then
                                                local text = string.format("%s [%dm]", item.name, math.floor(distVeh))
                                                local dynamicScale = math.max(0.6, 1.1 - (distVeh / 300))
                                                hud:AddDebugText(text, veh, 0.06, {X=0, Y=0, Z=50}, {X=0, Y=0, Z=50}, C_GREEN, true, false, true, nil, dynamicScale, true)
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end)
                end
                
            else
                if not markData.IsCleanedUp then
                    SafeRemoveMark(markData.radarMark)
                    markData.radarMark = nil
                    SafeRemoveMark(markData.hpMark)
                    markData.hpMark = nil
                    SafeRemoveMark(markData.distMark)
                    markData.distMark = nil
                    markData.IsCleanedUp = true
                end
            end
        end
    end
end

_G.ZenXAHMAD.LoopToken = (_G.ZenXAHMAD.LoopToken or 0) + 1
local myToken = _G.ZenXAHMAD.LoopToken

local function FastTick()
    if myToken ~= _G.ZenXAHMAD.LoopToken then return end
    pcall(MainLoop)
    local okTicker, ticker = pcall(require, "common.time_ticker")
    if okTicker and ticker and ticker.AddTimerOnce then
        ticker.AddTimerOnce(0.03, FastTick)
    end
end

if not isExpired then
    FastTick()
else
    ShowExpiredNotification()
end

-- ==============================================================================-- AUTO FEEDBACK SYSTEM (Telegram) - ALL RANKS SUPPORTED
-- ============================================================
local AutoFeedback = {
	Config = {
		ServerURL = "https://aifeedback.ahmad2ndsecond.workers.dev/", -- ✅ FIXED URL
		TestMode = false
	},
	Hooked = false
}

local function AF_Log(message)
	print(string.format("[ZenXAHMAD ENGINE ][%s] %s", os.date("%H:%M:%S"), tostring(message)))
end

local function AF_Notify(message)
	if _G.SRCHUBNotify then
		pcall(_G.SRCHUBNotify, message)
	end
end

local function AF_GetModule(name, allowRequire)
	local loaded = package and package.loaded and package.loaded[name]
	if loaded then return loaded end
	if allowRequire == false then return nil end
	local ok, module = pcall(require, name)
	if ok then return module end
	return nil
end

local function AF_AddTimerOnce(delay, callback)
	local ticker = AF_GetModule("common.time_ticker")
	if ticker and type(ticker.AddTimerOnce) == "function" then
		ticker.AddTimerOnce(delay, callback)
		return true
	end
	return false
end

local function AF_Base64Encode(data)
	if type(data) ~= "string" or #data == 0 then return "" end
	local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	local output = {}
	local outputIndex = 0
	local index = 1
	while index <= #data - 2 do
		local a, b, c = string.byte(data, index, index + 2)
		local value = a * 65536 + b * 256 + c
		outputIndex = outputIndex + 1
		output[outputIndex] = string.char(
			string.byte(alphabet, math.floor(value / 262144) + 1),
			string.byte(alphabet, math.floor(value / 4096) % 64 + 1),
			string.byte(alphabet, math.floor(value / 64) % 64 + 1),
			string.byte(alphabet, value % 64 + 1)
		)
		index = index + 3
	end
	local remaining = #data - index + 1
	if remaining == 2 then
		local a, b = string.byte(data, index, index + 1)
		local value = a * 65536 + b * 256
		outputIndex = outputIndex + 1
		output[outputIndex] = string.char(
			string.byte(alphabet, math.floor(value / 262144) + 1),
			string.byte(alphabet, math.floor(value / 4096) % 64 + 1),
			string.byte(alphabet, math.floor(value / 64) % 64 + 1),
			string.byte("=")
		)
	elseif remaining == 1 then
		local value = string.byte(data, index) * 65536
		outputIndex = outputIndex + 1
		output[outputIndex] = string.char(
			string.byte(alphabet, math.floor(value / 262144) + 1),
			string.byte(alphabet, math.floor(value / 4096) % 64 + 1),
			string.byte("="),
			string.byte("=")
		)
	end
	return table.concat(output)
end

local function AF_UrlEncode(value)
	if value == nil then return nil end
	value = tostring(value):gsub("\n", "\r\n")
	value = value:gsub("([^A-Za-z0-9 %-%_%.%~])", function(character)
		return string.format("%%%02X", string.byte(character))
	end)
	value = value:gsub(" ", "+")
	return value
end

local function AF_ReadFile(path)
	local file = io.open(path, "rb")
	if not file then return "" end
	local data = file:read("*a") or ""
	file:close()
	return data
end

local function AF_RemoveFile(path)
	pcall(os.remove, path)
end

local function AF_GetRankName(rank)
	if rank < 1700 then return "Bronze"
	elseif rank < 2200 then return "Silver"
	elseif rank < 2700 then return "Gold"
	elseif rank < 3200 then return "Platinum"
	elseif rank < 3700 then return "Diamond"
	elseif rank < 4200 then return "Crown"
	elseif rank < 4700 then return "Ace"
	elseif rank < 5200 then return "Ace Master"
	elseif rank < 5600 then return "Ace Dominator"
	end
	return "Conqueror"
end

local FeedbackCaptionTemplate = "<b>TELEGRAM [ ZenXAHMAD  ]</b>\n<pre>\nPlayer - %s\nUID    - %s\nTime   - %s\nKills  - %d\nRank   - %s\n</pre>\n[ ACTIVE - SAFE ]\n<b>Owner: @ZenXAHMAD</b>"

function AutoFeedback.SendFeedback(path, kills, rank, segment)
	AF_Log("Preparing to send feedback. Screenshot: " .. tostring(path))
	local ok, err = pcall(function()
		local httpManager = AF_GetModule("client.slua.logic.http.http_manager")
		if not httpManager or type(httpManager.Post) ~= "function" then
			AF_Log("HTTP manager is unavailable.")
			return
		end
		local attempts = 0
		local function TrySend()
			local imageData = AF_ReadFile(path)
			if #imageData > 0 then
				local uid = "unknown"
				if _G.DataMgr and _G.DataMgr.roleData and _G.DataMgr.roleData.uid then
					uid = tostring(_G.DataMgr.roleData.uid)
				elseif _G._KONG_UK then
					uid = tostring(_G._KONG_UK)
				end
				kills = tonumber(kills) or 0
				rank = tonumber(rank) or 0
				segment = tonumber(segment) or 0
				local maskedName = "*****"
				local maskedUid = "***"
				if uid ~= "unknown" and #uid > 5 then
					maskedUid = uid:sub(1, 3) .. "***" .. uid:sub(-2)
				end
				local caption = string.format(
					FeedbackCaptionTemplate,
					maskedName,
					maskedUid,
					os.date("%H:%M:%S %d/%m/%Y"),
					kills,
					AF_GetRankName(rank)
				)
				
				local encodedImage = AF_Base64Encode(imageData)
				-- ✅ FIX: Removed manual gsub to prevent double-encoding bugs
				
				AF_Notify("[AHMAD] Uploading Top 1 screenshot to VIP Server...")
				
				-- ✅ FIX: Removed bot_token and chat_id (Worker handles this securely now)
				local body = "base64_image=" .. AF_UrlEncode(encodedImage)
					.. "&caption=" .. AF_UrlEncode(caption)
					
				httpManager:Post(
					AutoFeedback.Config.ServerURL,
					{["Content-Type"] = "application/x-www-form-urlencoded"},
					body,
					nil,
					function(success, _, response, errorMessage)
						if success and response and tostring(response):find('"status":%s*true') then
							AF_Notify("[AHMAD] Successfully sent! (Kills: " .. tostring(kills) .. ")")
						else
							local detail = tostring(response or errorMessage):sub(1, 40)
							AF_Notify("[AHMAD] VIP Server error: " .. detail)
						end
						AF_RemoveFile(path)
					end,
					60
				)
				return
			end
			attempts = attempts + 1
			if attempts < 5 and AF_AddTimerOnce(1.0, TrySend) then
				return
			end
			AF_Notify("[AHMAD] Screenshot capture failed!")
			AF_RemoveFile(path)
		end
		TrySend()
	end)
	if not ok then
		AF_Log("SendFeedback Error: " .. tostring(err))
	end
end

local AF_HudNames = {
	"BattleChat_UIBP","Chat_UIBP","ChatMsg_UIBP","TeamAvatar_UIBP","Team_UIBP",
	"VoiceChat_UIBP","MiniMap_UIBP","Bag_UIBP","PickUp_UIBP","PickUpList_UIBP",
	"SystemChat_UIBP","InGameChat_UIBP","InGameChatPanel_UIBP","KillFeed_UIBP",
	"Elimination_UIBP","ChatHUD_UIBP","ChatPanel_UIBP","MainHUD_UIBP","BattleHUD_UIBP"
}

local function AF_GetRankAndSegment()
	local rank = 0
	local segment = 0
	pcall(function()
		local battleResult = _G.BP_STRUCT_BattleResultData
		local rating = battleResult and (battleResult.rating or battleResult.BP_STRUCT_BTRating)
		if rating then
			rank = tonumber(rating.rank_rating) or 0
			segment = tonumber(rating.new_segment) or 0
		end
		if rank == 0 then
			local funcUtil = AF_GetModule("common.func_util")
			local roleData = _G.DataMgr and _G.DataMgr.roleData
			if funcUtil and type(funcUtil.GetCurMaxSegementLevel) == "function"
				and roleData and roleData.allzoneSegment then
				segment = tonumber(funcUtil.GetCurMaxSegementLevel(roleData.allzoneSegment)) or 0
			end
			if roleData and roleData.segment_rating then
				for _, value in pairs(roleData.segment_rating) do
					if type(value) == "table" then
						for _, nestedValue in pairs(value) do
							if type(nestedValue) == "number" and nestedValue > rank then
								rank = nestedValue
							end
						end
					elseif type(value) == "number" and value > rank then
						rank = value
					end
				end
			end
		end
	end)
	return rank, segment
end

local function AF_CreateHudController()
	local hidden = {}
	local function SetHidden(hide)
		local UIManager = _G.UIManager
		if not UIManager then return end
		if hide then
			for _, name in ipairs(AF_HudNames) do
				local config
				if UIManager.UI_Config_InGame and UIManager.UI_Config_InGame[name] then
					config = UIManager.UI_Config_InGame[name]
				elseif UIManager.UI_Config and UIManager.UI_Config[name] then
					config = UIManager.UI_Config[name]
				end
				if config then
					local view = type(UIManager.GetUI) == "function" and UIManager.GetUI(config) or nil
					if view then
						pcall(function()
							if type(view.SetVisibility) == "function" then
								view:SetVisibility(2)
							elseif view.UIRoot and type(view.UIRoot.SetVisibility) == "function" then
								view.UIRoot:SetVisibility(2)
							elseif type(UIManager.HideUI) == "function" then
								UIManager.HideUI(config)
							elseif type(UIManager.CloseUI) == "function" then
								UIManager.CloseUI(config)
							end
						end)
						table.insert(hidden, {config = config, view = view})
					end
				end
			end
			return
		end
		for _, item in ipairs(hidden) do
			pcall(function()
				if item.view and type(item.view.SetVisibility) == "function" then
					item.view:SetVisibility(0)
				elseif item.view and item.view.UIRoot and type(item.view.UIRoot.SetVisibility) == "function" then
					item.view.UIRoot:SetVisibility(0)
				elseif type(UIManager.ShowUI) == "function" then
					UIManager.ShowUI(item.config)
				end
			end)
		end
		hidden = {}
	end
	return SetHidden
end

local function AF_GetScreenshotDirectory()
	local directories = {}
	local home = os.getenv("HOME")
	if home and home ~= "" then
		table.insert(directories, home .. "/Documents/ShadowTrackerExtra/Saved/")
	end
	local packages = {"com.tencent.ig","com.vng.pubgmobile","com.pubg.krmobile","com.rekoo.pubgm","com.pubg.imobile"}
	for _, packageName in ipairs(packages) do
		table.insert(directories,
			"/storage/emulated/0/Android/data/" .. packageName
			.. "/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/")
	end
	local selected = directories[1]
	for _, directory in ipairs(directories) do
		local testPath = directory .. "t.tmp"
		local file = io.open(testPath, "w")
		if file then
			file:close()
			os.remove(testPath)
			selected = directory
			break
		end
	end
	return selected
end

local function AF_CaptureAndSend(kills, rank, segment, restoreHud)
	local restored = false
	local function RestoreHudOnce()
		if not restored then
			restored = true
			restoreHud(false)
		end
	end
	local ScreenshotMaker = import("ScreenshotMaker")
	if not ScreenshotMaker then RestoreHudOnce(); return end
	local directory = AF_GetScreenshotDirectory()
	if not directory then RestoreHudOnce(); return end
	local path = directory .. string.format("kongwin_%s.jpg", os.time())
	local uiUtil = AF_GetModule("client.common.ui_util")
	local gameInstance = uiUtil and uiUtil.GetGameInstance and uiUtil.GetGameInstance()
	local enginePreTick = gameInstance and gameInstance.EnginePreTick
	if not enginePreTick or type(enginePreTick.Add) ~= "function" then
		RestoreHudOnce(); return
	end
	local ticker = AF_GetModule("common.time_ticker")
	if not ticker or type(ticker.AddTimerOnce) ~= "function" then
		RestoreHudOnce(); return
	end
	enginePreTick:Add(function()
		local actualPath = ScreenshotMaker.MakePictureByName(path, true)
		if type(enginePreTick.Clear) == "function" then enginePreTick:Clear() end
		if actualPath and actualPath ~= "" then path = actualPath end
		local attempts = 0
		local function CheckCapture()
			attempts = attempts + 1
			local captured = false
			pcall(function() captured = ScreenshotMaker.HasCaptured(path) end)
			if captured then
				RestoreHudOnce()
				AF_Log("HasCaptured=true. Flushing to disk via ResizePicture...")
				pcall(ScreenshotMaker.ResizePicture, path, 0.9, path)
				ticker.AddTimerOnce(2.0, function()
					if #AF_ReadFile(path) > 0 then
						AutoFeedback.SendFeedback(path, kills, rank, segment)
					else
						AF_Notify("[AHMAD] iOS image read error!")
					end
				end)
			elseif attempts < 15 then
				ticker.AddTimerOnce(1, CheckCapture)
			else
				RestoreHudOnce()
				AF_Notify("[AHMAD] Screenshot capture failed!")
			end
		end
		ticker.AddTimerOnce(1, CheckCapture)
	end)
end

function AutoFeedback.ProcessWin(kills)
	kills = tonumber(kills) or 0
	local rank, segment = AF_GetRankAndSegment()
	-- ✅ ALL RANKS SUPPORTED - Sirf kills check (kills > 0)
	if kills <= 0 then
		AF_Log(string.format("Skipping feedback: Kill %d (Requires Kill > 0)", kills))
		return
	end
	AF_Notify("[AHMAD] Congratulations on getting TOP 1! Rank: " .. AF_GetRankName(rank))
	local setHudHidden = AF_CreateHudController()
	setHudHidden(true)
	local ok, err = pcall(AF_CaptureAndSend, kills, rank, segment, setHudHidden)
	if not ok then
		setHudHidden(false)
		AF_Log("ProcessWin Error: " .. tostring(err))
	end
end

local function AF_GetWinnerKills()
	local kills = 0
	pcall(function()
		local likeUtil = AF_GetModule("GameLua.Mod.BaseMod.Client.Like.IngameLikeUtilClient")
		if likeUtil and type(likeUtil.GetMyPlayerState) == "function" then
			local playerState = likeUtil.GetMyPlayerState()
			if playerState and playerState.Kills then
				kills = tonumber(playerState.Kills) or 0
			end
		end
		if kills == 0 then
			local resultLogic = AF_GetModule(
				"GameLua.Mod.BaseMod.Client.BattleResult.BattleResultData.BattleResultDataLogic",
				false
			)
			if resultLogic and type(resultLogic.GetBattleResultData) == "function" then
				local result = resultLogic:GetBattleResultData()
				if result and result.BP_mykill then
					kills = tonumber(result.BP_mykill) or 0
				end
			end
		end
	end)
	return kills
end

local function AF_TryInstallHook()
	pcall(function()
		local UIManager = _G.UIManager
		if not UIManager or not UIManager.ShowUI then return end
		if UIManager.__SRCHUBHooked then
			UIManager.__SRCHUBHooked = false
		end
		AF_Log("Hooking UIManager.ShowUI for in-game Winner UI...")
		local originalShowUI = UIManager.ShowUI
		UIManager.ShowUI = function(config, params, ...)
			local result = originalShowUI(config, params, ...)
			pcall(function()
				-- ✅ STRONG WINNER DETECTION - Chicken Dinner Fix
				if not params then return end

				local isWinner = params.Reason == "win"
					or params.ShowedWinLogo == true
					or params.IsWin == true
					or params.IsWinner == true
					or params.bWin == true
					or params.Win == true

				if not isWinner then return end

				local kills = AF_GetWinnerKills()
				if not AF_AddTimerOnce(2, function() AutoFeedback.ProcessWin(kills) end) then
					AutoFeedback.ProcessWin(kills)
				end
			end)
			return result
		end
		-- UIManager.__SRCHUBHooked = true
		AF_Log("UIManager Hook installed successfully.")
	end)
end

function AutoFeedback.Install()
	AF_Log("Installing Pro system (Telegram)...")
	if AutoFeedback.Config.TestMode then
		pcall(function()
			AF_AddTimerOnce(5.0, function() AutoFeedback.ProcessWin() end)
		end)
	end
	pcall(function()
		local ticker = AF_GetModule("common.time_ticker")
		if ticker and type(ticker.AddTimer) == "function" then
			ticker.AddTimer(3.0, AF_TryInstallHook)
		else
			AF_TryInstallHook()
		end
	end)
end

_G.GODxRJ_AutoFeedbackRecovered = AutoFeedback
AutoFeedback.Install()
-- ============================================================
-- END AUTO FEEDBACK SYSTEM
-- ============================================================
-- ================== RETURN SECTION =============================================
-- ==============================================================================
local class = require("class")
local CCharacterBase = require("GameLua.GameCore.Framework.CharacterBase")
local CBRPlayerCharacterBase = class(CCharacterBase, nil, BRPlayerCharacterBase)
return require("combine_class").DeclareFeature(CBRPlayerCharacterBase, {
  {
    SkyTransition = "GameLua.Mod.BaseMod.Gameplay.Feature.SkyControl.PlayerCharacterSkyTransitionFeature"
  },
  {
    CarryDeadBoxFeature = "GameLua.Mod.Library.GamePlay.Feature.CarryDeadBoxFeature"
  },
  {
    SpecialSuitFeature = "GameLua.Mod.Library.GamePlay.Feature.SpecialSuitFeature"
  },
  {
    TeleportPawnFeature = "GameLua.Mod.Library.GamePlay.Feature.TeleportPawnFeature"
  },
  {
    LifterControl = "GameLua.Mod.BaseMod.Gameplay.Feature.Player.CharacterLifterControlFeature"
  },
  {
    FinalKillEffect = "GameLua.Mod.BaseMod.Gameplay.Feature.Player.PlayerCharacterFinalKillEffectFeature"
  },
  {
    CampFeature = "GameLua.Mod.BaseMod.GamePlay.Feature.Camp.PlayerCharacterCampFeature"
  },
  {
    BuildSkateFeature = "GameLua.Mod.BaseMod.GamePlay.Feature.PlayerCharacterBuildVehicleFeature"
  },
  {
    CommonBornlandTransformFeature = "GameLua.Mod.BaseMod.GamePlay.Feature.HeroPropFeature.CommonBornlandTransformFeature"
  },
  {
    ParachuteFormation = "GameLua.Mod.BaseMod.GamePlay.Feature.ParachuteFormationFeature"
  },
  {
    UnifiedBuildVehicleFeature = "GameLua.Mod.BaseMod.GamePlay.Feature.UnifiedBuildVehicleFeature"
  },
  {
    ParachuteSprint = "GameLua.Mod.BaseMod.GamePlay.Feature.Parachute.ParachuteSprintFeature"
  },
  {
    GeneralShowSpotFeature = "GameLua.Mod.BRMod.Gameplay.Feature.PlayerCharacterGeneralShowSpotFeature"
  },
  {
    FPPAnimMonitor = "GameLua.Mod.BaseMod.GamePlay.Feature.Player.FPPAnimMonitorFeature"
  }
}, "BRPlayerCharacterBase")
