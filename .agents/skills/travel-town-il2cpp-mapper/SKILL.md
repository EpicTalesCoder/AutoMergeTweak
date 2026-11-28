---
name: travel-town-il2cpp-mapper
description: Extract and map Unity IL2CPP v29/v31 classes, signals, fields, and gameplay mechanics from a decrypted Travel Town IPA (global-metadata.dat) without requiring Node upgrades or runtime execution. Use when updating game offsets, discovering MergeEngine/Producer/Order/Bubble/Tutorial classes, or auditing a new IPA version.
---

# Travel Town IL2CPP Mapper

## Mục tiêu
Phân tích tĩnh `Payload/TravelTown.app/Data/Managed/Metadata/global-metadata.dat` (IL2CPP v31) từ IPA đã decrypt (`cryptid 0`) để lập bản đồ cơ chế game phục vụ QA và nâng cấp Auto-Play.

## Công cụ kèm theo
- Script phân tích Python (chạy được trên Python 3.9+ không cần thư viện ngoài): `scripts/inspect_il2cpp.py`
- Dữ liệu tham chiếu đã trích xuất cho bản `2.12.1841`: `references/travel_town_2.12.1841_map.json`

## Quy trình sử dụng
1. Kiểm tra trạng thái decrypt và bundle info của IPA:
   ```bash
   bsdtar -xf "/duong/dan/TravelTown.ipa" -C /tmp/tt_check Payload/TravelTown.app/Info.plist Payload/TravelTown.app/Frameworks/UnityFramework.framework/UnityFramework
   otool -l /tmp/tt_check/Payload/TravelTown.app/Frameworks/UnityFramework.framework/UnityFramework | grep -A 5 LC_ENCRYPTION_INFO
   ```
   Xác nhận `cryptid 0`.
2. Quét assembly `TravelTown.MergeBoard.dll` và `TravelTown.Main.dll`:
   ```bash
   python3 scripts/inspect_il2cpp.py --ipa "/duong/dan/TravelTown.ipa" --assembly TravelTown.MergeBoard.dll --limit 50
   python3 scripts/inspect_il2cpp.py --ipa "/duong/dan/TravelTown.ipa" --query "MergeEngine.ECS.Systems" --limit 80 --json-out references/travel_town_map.json
   ```
3. Đối chiếu các nhóm class trọng yếu trước khi chỉnh logic nhận diện hoặc auto-play:
   - **Bàn cờ & Merge:** `Merger.MergeBoard.ViewModel.MergeBoardHintViewModel`, `MergeBoardSelectorViewModel`, `MergeBoardItemCreatorViewModel`
   - **Generator & Spawn:** `Merger.ItemGenerator.ItemGeneratorService`, `MergeEngine.ECS.Systems.Items.Producers.ProduceSystem`, `SpawnerSystem`
   - **Đơn hàng & Kho:** `MergeEngine.Service.Orders`, `BoardQueueOrder`, `IInventoryModel`
   - **Khóa / Mạng nhện / Tutorial:** `MergingAndProducerTutorialRecovery` (`IsBoxedAtPosition`), `BoardTileLevelUnlockSystem`, `BubbledItemsConfigurationModel`
   - **QA/Debug có sẵn:** `StompyRobot.SRDebugger.dll`
