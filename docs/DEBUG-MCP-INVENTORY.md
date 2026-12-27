# P07-T08 本機 MCP：遊戲控制對照表

以下是文明分支本版逐項審閱的穩定 ID；工具會重新查詢目前畫面並檢查可見、可編輯狀態。未列入的新控制項預設拒絕，僅以類型與未審閱個數列出，不回傳文字內容。

## BUTTONS (78)

`Settings`, `TabObserve`, `TabMap`, `TabResidents`, `TabBuild`, `TabTribes`, `TabMore`, `TribeEconomy`, `TribeDiplomacy`, `MoreWorld`, `MoreSave`, `MoreAI`, `MoreHelp`, `RunPause`, `Step`, `FullMap`, `DetailMap`, `FitDetail`, `Rotate`, `ZoomIn`, `ZoomOut`, `PanLeft`, `PanRight`, `PanUp`, `PanDown`, `CloseSelectionCard`, `FocusObject`, `SelectionCardDetails`, `ChronicleToggle`, `CloseChronicle`, `ChronicleHistory`, `ChroniclePeople`, `ChronicleNations`, `ChronicleBattle`, `ChronicleSetup`, `ChronicleFollow`, `ChronicleBattleFocus`, `CivilizationSetup`, `ApplySelection`, `ClearSelection`, `Undo`, `Redo`, `Spawn`, `Generate`, `ActivateEcology`, `EcologyDemo`, `ResidentialDemo`, `SurvivalDemo`, `TribalDemo`, `PlayableDemo`, `StartCivilization`, `StartValley`, `LocateTribe`, `FoundTribe`, `SendTribeOrder`, `Pact`, `DeclareWar`, `Betray`, `Peace`, `Save`, `Load`, `Previous`, `AutoLoad`, `AutoPrevious`, `BeginnerTutorial`, `TutorialStart`, `TutorialLocate`, `TutorialPlaceFood`, `TutorialStep`, `TutorialObserve`, `TutorialFinish`, `TutorialRestart`, `TutorialSkip`, `Language`, `DisplayResolutionReset`, `AIProfileSave`, `AIAssign`, `AITrigger`

## OPTIONS (32)

`Mode`, `Speed`, `Tool`, `Terrain`, `Species`, `Follow`, `Deposit`, `DisplayResolution`, `HudTextSize`, `TribeRoster`, `TribeSpecies`, `TribeAction`, `HarvestResource`, `Building`, `TradeTarget`, `TradeGive`, `TradeReceive`, `NationPolicy`, `DiplomacyActor`, `DiplomacyTarget`, `AIActorType`, `AIActor`, `AIAgentProfile`, `ChronicleResident`, `ChronicleProfile0`, `ChronicleProfile1`, `ChronicleProfile2`, `ChronicleProfile3`, `ChronicleProfile4`, `ChronicleProfile5`, `ValleyProfile0`, `ValleyProfile1`

## NUMBERS (14)

`Radius`, `Elevation`, `Amount`, `Density`, `WorldWidth`, `WorldHeight`, `TribePopulation`, `HarvestAmount`, `CraftBatches`, `TradeGiveAmount`, `TradeReceiveAmount`, `AIPeriod`, `AIBudget`, `ChronicleBudget`

## TOGGLES (11)

`Grid`, `GuardDuty`, `CombatRule`, `NewWorldEcology`, `AutosaveEnabled`, `HudLargeText`, `AIToggle`, `AIRequiresKey`, `AILlamaCppCompatibility`, `AIPauseOnFailure`, `ChronicleModelsOnly`

## FIELDS (4)

`Seed`, `AIModel`, `AIProfileID`, `AIEndpoint`

## PROTECTED (6)

`AICredential`, `AIKeySave`, `AIKeyRemove`, `AITailnetHttp`, `DebugMcpToggle`, `DebugMcpPair`

PROTECTED 僅能在遊戲內手動操作。3D／2D 地圖互動以 map 工具及 Pan、Zoom、Rotate、FullMap、FitDetail 對應，不合成滑鼠事件；右鍵角色生成也用 map spawn。物件操作保持原有遊戲規則。系統視窗、剪貼簿內容、憑證與未審閱擴充不屬於遊戲查修控制。