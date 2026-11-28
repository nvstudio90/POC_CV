# Báo cáo nghiệm thu POC_CV & Hướng dẫn gán nhãn / fine-tune model trên Google Colab

| Mục | Giá trị |
|---|---|
| Ngày thực hiện | 28/11/2026 |
| Nhánh / commit | `feature/optimizeWithGPU` @ `d1c42f5` ("fix out of memory") |
| Bản build | Debug, `CODE_SIGNING_ALLOWED=NO` |
| Môi trường | Xcode 26.2 (17C52), iOS Simulator **iPhone 16 Pro – iOS 18.6**, máy Mac Apple M4 Pro / 24 GB RAM |
| Dữ liệu thử | `POC_CV/Assets/test.MOV` (video giao thông Hà Nội, 27 giây, đi kèm app) |
| Người thực hiện | Claude Code (chạy tự động trên simulator theo yêu cầu) |

Tài liệu gồm 2 phần:

- **Phần A – Kết quả nghiệm thu** chạy trên iOS Simulator.
- **Phần B – Hướng dẫn chi tiết** gán nhãn dữ liệu và fine-tune 3 model (phát hiện xe, định vị biển số, OCR) trên Google Colab, rồi đưa model mới trở lại app.

---

# PHẦN A – KẾT QUẢ NGHIỆM THU

## A0. Cập nhật: đã sửa L-01, L-02, L-03 và kiểm thử lại (28/11/2026)

Các mục A1–A7 bên dưới giữ nguyên kết quả **lần nghiệm thu đầu (trước khi sửa)** để đối chiếu. Mục này tóm tắt bản sửa và kết quả kiểm thử lại trên cùng simulator, cùng video. Thay đổi chưa được commit, đang nằm trong working tree của nhánh `feature/optimizeWithGPU`.

### Thay đổi trong code

| File | Thay đổi |
|---|---|
| `Service/Tracking/VehicleTracker.swift` | **L-01:** mọi request bị bỏ (track bị xoá, reset, seed lại) được đưa vào hàng chờ và **perform thêm 1 lần với `isLastFrame = true`** ở khung kế tiếp, trước khi chạy các tracker đang hoạt động, để Vision giải phóng tracker. Chỉ seed lại tracker khi IoU giữa hộp tracker và detection < 0,5; nếu không thì giữ tracker vì hộp của tracker mới hơn detection. Giới hạn tối đa 10 track đồng thời; khi tạo track mới thì ưu tiên xe lớn trước. Ghi log khi tracking thất bại (1 lần cho mỗi chuỗi lỗi) và log vòng đời track (mức debug). |
| | **L-02:** ghép track có xét lớp: cùng lớp cần IoU ≥ 0,30, khác lớp cần ≥ 0,60. Track đang **rời khung** (chạm mép trái/phải/dưới) bị xoá sau 2 lần detector không thấy (track thường là 5 lần). Gộp track trùng: một track không được xác nhận mà trùng > 45% IoU với track vừa được xác nhận sẽ bị gộp; ID đang có biển số được giữ lại và nhận hộp + tracker của track kia. |
| `Service/Tracking/VehicleDetector.swift` | **L-02:** `allowedClassIndices = [2, 3, 5, 7]` (car, motorcycle, bus, truck của COCO) thay cho `nil`. |
| `Service/Tracking/TrackingModels.swift` | Thêm `classIndex` và `hasPlateInfo` cho `TrackedVehicle`. |
| `Presentation/Home/HomeViewModel.swift` | **L-03:** sau khi tua lúc đang pause, lấy 1 khung tại vị trí mới từ `AVPlayerItemVideoOutput` (thử lại tối đa 20 lần, cách nhau 30 ms) và đẩy ra màn hình. Bỏ qua nếu đã có lần tua, Play hoặc Stop mới hơn. |

### Kết quả kiểm thử lại

Build: thành công, 0 lỗi, không thêm warning mới. App chạy 2 lượt có quét 1 ảnh/giây: lượt từ 00:05 và lượt từ lúc mở app (00:00), cộng thêm các thao tác tua/pause.

| Chỉ số | Trước sửa | Sau sửa |
|---|---|---|
| Lỗi `Exceeded maximum allowed number of Trackers` | 46.624 | **0** |
| Lần tracking của Vision thất bại | Gần như mọi khung (sau ~3 s) | **0** |
| Ô tô đọc đúng biển / đọc sai | 5/6 – 0 | 5/6 – 0. Camry `30A-614.58`: ở lượt chạy có log thì đọc được nhưng quá muộn, khi xe đã ra mép (xem L-04) |
| Hộp ma còn lại sau khi xe rời khung | 4/5 xe | **0** trong các ảnh chụp |
| Hai hộp cho cùng một xe | 1 lần (Honda, 00:04) | **0** trong các ảnh chụp |
| Nhãn trôi sang đối tượng khác | Có (nhãn taxi bám vào xe máy) | Không quan sát thấy |
| Hộp lệch so với thân xe | Thường xuyên, lệch sang phải | Khớp thân xe trong các ảnh chụp |
| Nhãn Innova `29A-901.01` xuất hiện lần đầu | 00:10 | 00:08–00:09 |
| TC-10: tua khi đang pause | Khung hình không đổi | **Đạt**: hình cập nhật đúng khi tua tới 00:16 và tua lùi về 00:03; bấm Play phát tiếp từ vị trí mới |

Thống kê vòng đời track trong lượt chạy đầy đủ (từ log debug): tạo 73 track, xoá 65 track. Lý do xoá: 19 do rời khung, 14 do detector không còn xác nhận, 12 do tracker mất bám, 20 do trùng lặp. Có 2 lần gộp giữ lại ID đã có biển số.

Ảnh minh chứng sau sửa: [fixed_sweep_00-14s.png](report_assets/fixed_sweep_00-14s.png) (ô đầu tiên là màn hình khởi động), [fixed_sweep_15-27s.png](report_assets/fixed_sweep_15-27s.png), [fix_seek_paused.png](report_assets/fix_seek_paused.png), [fix_play_after_seek.png](report_assets/fix_play_after_seek.png).

### Điểm mới cần lưu ý: chi phí CPU của tracking

| Chỉ số (simulator, phát ở 30 FPS) | Trước sửa | Sau sửa |
|---|---|---|
| CPU | 100–134% | **376–538%** |
| RSS | 409–431 MB | 517–654 MB |
| `phys_footprint` (đỉnh) | 933 MB (972 MB) | 284 MB (392 MB) |

CPU tăng vì **optical-flow tracking giờ mới thực sự chạy**. Trước khi sửa, mọi lần tracking của Vision đều thất bại ngay nên gần như không tốn CPU. Video vẫn phát đúng thời gian thực trên simulator. Cần đo trên iPhone thật trước khi kết luận (xem L-10 mới ở A6). Hướng giảm tải nếu cần: `trackingLevel = .fast`, giảm `maxActiveTracks`, chạy tracking ở 15 FPS, hoặc chỉ track xe đủ lớn để OCR.

### Giới hạn của lần kiểm thử lại

Chỉ chạy trên simulator, với một video. Ảnh chụp lấy mẫu 1 ảnh/giây nên có thể bỏ lỡ lỗi chỉ xuất hiện chớp nhoáng giữa hai lần chụp. Các quy tắc mới (ngưỡng IoU, quy tắc mép khung trái/phải/dưới) được chỉnh cho camera nhìn dọc đường như video này; cần kiểm lại với góc camera khác.

**Kết luận sau sửa:** hạng mục tracking (TC-05, TC-15) và tua khi pause (TC-10) chuyển từ ❌ sang ✅ trên simulator. Việc còn lại trước khi nghiệm thu chính thức: L-04, và đo CPU/bộ nhớ trên thiết bị thật (L-05, L-10).

## A0b. Cập nhật 2: đã sửa L-04 và L-11 (28/11/2026)

### Thay đổi trong code

| File | Thay đổi |
|---|---|
| `LicensePlateRecognizer.swift` | **L-11:** khi output của model đã là xác suất (không âm, tổng = 1), dùng thẳng xác suất của ký tự thắng, không áp softmax lần nữa. Nếu model xuất logits thì vẫn tính softmax như cũ. |
| `TrackingEngine.swift` | **L-04:** <br>• **OCR chạy trên khung hình và hộp của chính lần detection** (gửi ngay trong callback của detector), không dùng khung render hiện tại cắt theo hộp tracker có thể bị trễ. <br>• Lần đọc thất bại được **thử lại sau 0,25 s** (tối đa 4 lần nếu xe không lớn thêm; xe lớn gấp 1,4 lần thì được tính lại từ đầu). <br>• Chỉ chấp nhận kết quả **đúng định dạng biển số và có độ tin cậy ≥ 0,85**. Kết quả bị loại được tính là thất bại và sẽ thử lại. <br>• Job bị đẩy khỏi hàng đợi không tính là một lần thử. |
| `HierarchicalDetectionPipeline.swift` | **L-04:** không OCR biển số chạm mép crop xe, vì đó là biển bị cắt. Quy tắc này bao gồm cả biển chạm mép khung hình. |
| `AsyncDetectionCoordinator.swift` | **L-04:** hàng đợi OCR ưu tiên **xe lớn (gần) trước**, sau đó đến lần đọc đầu tiên trước lần thử lại. Khi đầy thì loại job có ưu tiên thấp nhất và báo riêng qua `onPlateJobDropped`. Callback detection trả thêm khung hình đã dùng. |
| `VehicleTracker.swift`, `TrackingModels.swift` | `reconcile` trả về hộp detection đã xác nhận từng track. Thêm log debug vòng đời track, OCR và hàng đợi (subsystem `com.poccv.tracking`, chỉ hiện khi xem log ở mức debug). |
| `Service/Tracking/README.md` | Cập nhật sơ đồ luồng: OCR được gửi từ vòng detector, không còn từ vòng render. |

### Quá trình sửa (các phương án đã thử)

| Phiên bản | Kết quả trên simulator | Vấn đề |
|---|---|---|
| Thử lại sau 0,25 s + loại biển chạm mép **khung hình** | 2 lượt: Camry 1/2; taxi Kia 1/2 | Thử lại làm tràn hàng đợi (36–40 job bị loại mỗi lượt), job bị loại bị tính là thất bại; taxi Kia bị bỏ đói |
| + hàng đợi ưu tiên "lần đọc đầu > thử lại" | 2 lượt: đủ 6 xe nhưng **chấp nhận `30A-614.5` (sai)** ở cả 2 lượt | Biển bị cắt bởi mép **crop xe** (hộp tracker hẹp hơn xe), độ tin cậy vẫn 0,989 |
| + loại biển chạm mép crop xe | 3 lượt: Camry 0/3, Kia 2/3 | Hộp tracker trễ so với xe đi ngang nhanh (~1.400 px/s) nên crop cắt mất biển; lần thử lại của Kia bị các xe nhỏ ở xa chiếm chỗ |
| **+ OCR trên khung/hộp của detection, ưu tiên xe lớn (bản cuối)** | **3 lượt: đủ 6/6 biển cả 3 lượt, 0 đọc sai** | — |

### Kết quả bản cuối (3 lượt chạy toàn bộ video)

| Chỉ số | Trước (sau A0) | Lượt 12 | Lượt 13 | Lượt 14 |
|---|---|---|---|---|
| Biển đọc đúng | 5/6 (Camry sót hoặc muộn) | **6/6** | **6/6** | **6/6** |
| Lần đọc sai được chấp nhận | 0 | 0 | 0 | 0 |
| Kết quả bị loại vì độ tin cậy < 0,85 | (không có ngưỡng) | 0 | 1 (`30L-61329`, 0,77) | 1 (`30V 4495`, 0,84) |
| Camry `30A-614.58`: khung đọc được | — | t=23,69 | t=23,68 | t=23,71 |
| Số lần gửi OCR / job bị loại khỏi hàng đợi | 87 / 3 | 127 / 6 | 130 / 8 | 132 / 9 |
| Lỗi tracker Vision | 0 | 0 | 0 | 0 |
| CPU trung vị (simulator) | ~450% | 446% | 467% | 448% |

Nhãn Camry hiện trên màn hình ở 00:24 trong cả 3 lượt. Ở lượt 13, nhãn hiện khi xe còn nằm trọn trong khung ([l04_fixed_22-25s.png](report_assets/l04_fixed_22-25s.png), mỗi hàng là một lượt). Taxi Kia được đọc ngay từ lần detection đầu tiên (t=0,00).

### Giới hạn

- Chỉ kiểm trên simulator với một video. Ngưỡng 0,85 và chu kỳ thử lại 0,25 s được chọn theo số đo trên video này.
- Khi chạy offline trên toàn video, khoảng 1/3 số lần đọc sai mà vẫn khớp regex có độ tin cậy ≥ 0,85 (ví dụ `30A-81235` 0,90, `30V-4405` 0,96). Trong 3 lượt cuối không lần nào lọt qua, nhưng chưa đảm bảo cho dữ liệu khác. Bước tiếp theo nên là **bỏ phiếu qua nhiều lần đọc** cho mỗi xe (chỉ hiển thị khi ≥ 2 lần đọc trùng nhau), hoặc fine-tune OCR (Phần B).
- Độ trễ từ khung đọc được tới lúc hiện nhãn vẫn khoảng 0,25–0,35 s trên simulator. Cần đo lại trên iPhone thật.

## A1. Kết luận nhanh (lần nghiệm thu đầu, trước khi sửa)

**Kết luận: ĐẠT CÓ ĐIỀU KIỆN.** Có thể chấp nhận cho mục đích POC (đọc được biển số), nhưng **phải sửa lỗi L-01 trước khi đánh giá tiếp trên thiết bị thật**.

| Hạng mục | Kết quả |
|---|---|
| Build & khởi chạy | ✅ Đạt: build thành công, 0 lỗi; app tự phát video khi mở |
| Điều khiển phát (Play/Pause/Replay/FPS/Timeline) | ✅ Đạt, **trừ** tua khi đang tạm dừng (L-03) |
| Đọc biển số ô tô | ✅ Đạt một phần: **5/6** xe đọc đúng, **0** lần đọc sai, bỏ sót 1 xe (L-04) |
| Bám theo xe (tracking 30 FPS) | ❌ **Không đạt**: tracker của Vision cạn tài nguyên chỉ vài giây sau khi mở app, sinh **46.624** lỗi trong log; hộp bao bị trễ, lệch, có "hộp ma" (L-01, L-02) |
| Ổn định / bộ nhớ (trên simulator) | ✅ Không crash trong ~7 phút chạy; RSS ổn định 409–431 MB khi phát, không tăng dần |
| Test tự động | ⚠️ Không áp dụng: dự án chưa có test target (unit/UI test) |

> **Lưu ý về môi trường:** Simulator chạy Core ML trên CPU/GPU của Mac, **không có Neural Engine**. Vì vậy số liệu hiệu năng và bộ nhớ ở đây **không đại diện** cho iPhone thật. Phần chức năng và logic thì vẫn đúng như trên máy thật. Cần đo lại hiệu năng trên thiết bị (xem A6).

## A2. Phạm vi & phương pháp

1. Build scheme `POC_CV` cho simulator bằng `xcodebuild`, ghi lại warning/error.
2. Cài và mở app trên iPhone 16 Pro simulator. Ghi log hệ thống của tiến trình `POC_CV` trong suốt phiên (`simctl spawn … log stream`).
3. Kiểm thử thủ công từng luồng UI: phát tự động, Pause, Play, kết thúc video, Replay, tua timeline (khi đang dừng và khi đang phát), thanh FPS (1 → 60 → 30).
4. **Quét có hệ thống**: phát lại ở 30 FPS, chụp 1 ảnh/giây trong suốt 27 giây video, đối chiếu từng xe ô tô có biển trước nhìn rõ với kết quả app hiển thị.
5. Đo RSS/CPU của tiến trình mỗi 2 giây trong lúc phát lặp ở 60 FPS, đo `phys_footprint` bằng `footprint`.
6. Đọc lại mã nguồn để xác định nguyên nhân gốc của các lỗi quan sát được.

## A3. Kết quả các test case

| ID | Test case | Kết quả mong đợi | Kết quả thực tế | Đánh giá |
|---|---|---|---|---|
| TC-01 | Build Debug cho simulator | Build thành công | `BUILD SUCCEEDED`, 0 lỗi, 2 warning (xem L-07) | ✅ Đạt |
| TC-02 | Mở app | Tự tải video có sẵn và phát | Video phát ngay, trạng thái "Playing. Detecting up to 30 FPS." | ✅ Đạt |
| TC-03 | Hiển thị video | Đúng hướng, đúng tỉ lệ (aspect-fit) | Đúng hướng, có viền đen trên/dưới | ✅ Đạt |
| TC-04 | Đọc biển số ô tô | Hiện nhãn biển số đúng trên từng xe | 5/6 xe đúng, 0 sai, sót 1 (bảng A4) | ⚠️ Đạt một phần |
| TC-05 | Hộp bao bám theo xe | Hộp khớp thân xe, mất khi xe rời khung | Hộp trễ/lệch phải, hộp ma ở mép trái, 1 lần 2 hộp trùng nhau | ❌ Không đạt |
| TC-06 | Pause | Dừng hình, nút đổi thành "Play" | "Paused at 00:01.", hình đứng yên | ✅ Đạt |
| TC-07 | Hết video | Trạng thái kết thúc | "Playback completed. Tap Replay to start again.", nút "Play" | ✅ Đạt |
| TC-08 | Bấm Play sau khi hết video | Phát lại từ đầu | Phát lại từ 00:00 | ✅ Đạt |
| TC-09 | Replay | Phát lại từ đầu | Phát lại từ 00:00, tracking được reset | ✅ Đạt |
| TC-10 | Tua timeline **khi đang Pause** | Khung hình nhảy tới vị trí mới | Thông báo "Seeked to 00:16." nhưng **hình vẫn đứng ở 00:01** | ❌ Không đạt (L-03) |
| TC-11 | Tua rồi bấm Play | Phát tiếp từ vị trí mới | Phát tiếp từ 00:16 | ✅ Đạt |
| TC-12 | Kéo thanh FPS 30 → 1 → 60 → 30 | Nhãn và trạng thái cập nhật | "1 FPS" / "Detecting up to 1 FPS." cập nhật đúng | ✅ Đạt (ghi chú: ở 1 FPS không thấy hộp/nhãn nào trong ảnh chụp, đây là suy giảm có thể đoán trước) |
| TC-13 | Bộ nhớ khi phát lặp | Không tăng dần | RSS 409–431 MB trong 15 lần đo, không tăng dần | ✅ Đạt (trên simulator) |
| TC-14 | Crash | Không crash | Không crash, không có crash report | ✅ Đạt |
| TC-15 | Log lỗi khi chạy | Không có lỗi lặp | **46.624** dòng `Exceeded maximum allowed number of Trackers` | ❌ Không đạt (L-01) |
| TC-16 | Unit/UI test tự động | Chạy được | Không có test target | ⚠️ Không áp dụng (L-08) |

Ảnh minh chứng: [tc_paused.png](report_assets/tc_paused.png), [tc_seek_paused.png](report_assets/tc_seek_paused.png), [tc_completed.png](report_assets/tc_completed.png), [tc_fps1.png](report_assets/tc_fps1.png).

## A4. Kết quả nhận diện biển số theo từng xe

Chỉ tính **ô tô có biển trước nhìn rõ và đủ lớn**. Theo thiết kế, app chỉ chạy OCR khi chiều cao xe ≥ max(64 px, 10% chiều cao khung hình). Xe máy trong video đều đi ngược về phía camera, mà xe máy Việt Nam chỉ có biển sau, nên xe máy nằm ngoài phạm vi đánh giá của video này.

| # | Xe | Biển thực tế | Xuất hiện | App hiển thị | Ghi chú tracking |
|---|---|---|---|---|---|
| 1 | Taxi Kia trắng | 29A-331.85 | 00:00–00:03 | ✅ `29A-331.85` | Sau khi xe ra khỏi khung, nhãn còn bám ở mép trái và **trôi sang một xe máy** (00:03–00:04) |
| 2 | SUV Honda xám | 30A-612.35 | 00:03–00:05 | ✅ `30A-612.35` | 00:04 có **2 hộp trùng** cùng nhãn; 00:05 có hộp ma phủ mặt đường |
| 3 | MPV Toyota bạc | 29A-901.01 | 00:08–00:12 | ✅ `29A-901.01` | 00:10 hộp lệch phải; 00:12 hộp ma ở mép trái |
| 4 | Sedan Toyota vàng cát | 30A-613.29 | 00:16–00:20 | ✅ `30A-613.29` | 00:21–00:22 hộp ma ở mép trái |
| 5 | SUV Hyundai bạc | 30V-4495 | 00:21–00:22 | ✅ `30V-4495` | 00:22 hộp lệch phải, đè lên người đi xe đạp |
| 6 | Sedan Toyota đen | 30A-614.58 | 00:23–00:24 | ❌ Không hiển thị | Biển rõ, xe lớn, **sót ở cả 2 lượt chạy** (L-04) |

**Tổng hợp:** recall 5/6 ≈ **83%**, precision 5/5 = **100%** (không có biển đọc sai). Định dạng hiển thị (`30A-612.35`, `30V-4495`) đúng chuẩn biển Việt Nam.

Ảnh quét 1 giây/ảnh (đã cắt vùng video, có ghi mốc thời gian):

- 00:03–00:17: [report_assets/sweep_00-17s.png](report_assets/sweep_00-17s.png)
- 00:18–00:27: [report_assets/sweep_18-27s.png](report_assets/sweep_18-27s.png)
- Lượt chạy đầu: [00:16](report_assets/run1_00-16s.png), [00:20](report_assets/run1_00-20s.png), [00:22](report_assets/run1_00-22s.png)

## A5. Hiệu năng & bộ nhớ (trên simulator)

| Chỉ số | Giá trị | Ghi chú |
|---|---|---|
| RSS khi đang phát (60 FPS, 15 mẫu/30 giây) | 409 – 431 MB | Dao động quanh một mức, không tăng dần: không thấy rò rỉ trong một lượt phát |
| `phys_footprint` sau ~6 phút, nhiều lần Replay | 933 MB (đỉnh 972 MB) | Gồm cả IOSurface/bộ đệm GPU. Cao, **cần đo lại trên máy thật** vì commit gần nhất là "fix out of memory" |
| CPU khi phát | 100 – 134% (≈1–1,3 nhân M4 Pro) | Core ML trên simulator không dùng ANE nên không đại diện cho máy thật |
| CPU khi dừng / hết video | 0,5 – 2,6% | Timer phân tích được dừng đúng |
| Kích thước app (Debug) | 75 MB | 3 model ~13,7 MB, video test 56 MB |

## A6. Danh sách lỗi & khuyến nghị

Mức độ: **Cao** = chặn tính năng chính · **Trung bình** = sai hành vi nhưng có cách tránh · **Thấp** = chất lượng mã / cấu hình.

### L-01 (Cao): Rò rỉ tracker của Vision làm tracking optical-flow ngừng hoạt động (✅ ĐÃ SỬA, xem A0)

- **Hiện tượng:** Log có **46.624** lỗi `Vision … Error code: 9 … Exceeded maximum allowed number of Trackers for a tracker type: VNObjectTrackerRevision2Type`. Lỗi đầu tiên xuất hiện lúc 08:42:36, khoảng 3 giây sau khi tiến trình khởi động (08:42:32), rồi lặp liên tục suốt phiên.
- **Nguyên nhân gốc** (đọc trong [VehicleTracker.swift](POC_CV/Service/Tracking/VehicleTracker.swift)):
  - [VehicleTracker.swift:175](POC_CV/Service/Tracking/VehicleTracker.swift:175): mỗi lần detector hiệu chỉnh (`correct`), code **tạo một `VNTrackObjectRequest` mới** và bỏ request cũ. Tracker cũ vẫn bị `VNSequenceRequestHandler` giữ lại.
  - [VehicleTracker.swift:199-202](POC_CV/Service/Tracking/VehicleTracker.swift:199) (`remove`) và [VehicleTracker.swift:140-145](POC_CV/Service/Tracking/VehicleTracker.swift:140) (`reset`): có đặt `isLastFrame = true` nhưng xoá request ngay, **không bao giờ `perform` thêm lần nào**. Vision chỉ giải phóng tracker khi request có `isLastFrame = true` được thực thi thêm một lần.
  - Detector chạy ~10–30 lần/giây nên số tracker chạm giới hạn của Vision chỉ sau vài giây. Từ đó mọi lần `sequenceHandler.perform` đều ném lỗi, và nhánh `catch` ở [VehicleTracker.swift:50-53](POC_CV/Service/Tracking/VehicleTracker.swift:50) **im lặng trả về hộp cũ**. Kết quả là hộp bao chỉ được cập nhật khi detector chạy, gây trễ, lệch, và hộp ma (L-02).
- **Hướng sửa đề xuất** (cần kiểm chứng sau khi sửa):
  ```swift
  // 1) correct(): tái sử dụng request cũ, chỉ "seed" lại vị trí, KHÔNG tạo tracker mới
  let normalized = VisionGeometry.normalizedRect(fromImageRect: detection.rect, imageSize: imageSize)
  vehicle.trackingRequest.inputObservation = VNDetectedObjectObservation(boundingBox: normalized)

  // 2) remove()/reset(): chuyển request vào hàng "retiring", perform thêm 1 lần với isLastFrame = true
  private var retiring: [VNTrackObjectRequest] = []
  private func remove(id: UUID) {
      guard let vehicle = vehicles.removeValue(forKey: id) else { return }
      vehicle.trackingRequest.isLastFrame = true
      retiring.append(vehicle.trackingRequest)
  }
  // trong track(): try sequenceHandler.perform(requests + retiring, on: …); retiring.removeAll()
  ```
  Thêm vào đó: giới hạn số track đồng thời (ví dụ ≤ 10), và log hoặc đếm lỗi trong nhánh `catch` thay vì nuốt im lặng.

### L-02 (Cao): Hộp ma, nhãn trôi sang đối tượng khác, hộp trùng (✅ ĐÃ SỬA, xem A0)

- **Hiện tượng:** Sau khi xe rời khung, hộp kèm nhãn biển số vẫn nằm ở mép trái 1–2 giây (4/5 xe). Nhãn `29A-331.85` của taxi trôi sang một xe máy. Xe Honda có 2 hộp trùng cùng nhãn (00:04).
- **Nguyên nhân:**
  1. Do L-01: hộp không được optical flow cập nhật nên đứng yên khi xe đã đi.
  2. `VehicleDetector.Constants.allowedClassIndices = nil` ([VehicleDetector.swift:18](POC_CV/Service/Tracking/VehicleDetector.swift:18)). Model `yolo26n` hiện tại là bản **COCO 80 lớp** (đã xác nhận qua metadata), nên người, đồ vật… cũng thành "xe" và có thể ghép IoU vào track cũ, thừa hưởng nhãn biển số.
  3. Ghép track bằng IoU ≥ 0,30 không xét lớp. Khi hộp bị trễ, IoU với detection mới < 0,30 nên một track mới được tạo cho cùng chiếc xe, sinh ra hộp trùng.
- **Hướng sửa:** Sửa L-01 trước. Đặt `allowedClassIndices = [2, 3, 5, 7]` (car, motorcycle, bus, truck theo COCO), đúng như README module Tracking đã khuyến nghị. Xoá track khi hộp chạm hoặc vượt mép khung. Gộp các track có IoU hoặc độ chứa nhau cao.

### L-03 (Trung bình): Tua timeline khi đang Pause không cập nhật khung hình (✅ ĐÃ SỬA, xem A0)

- **Hiện tượng:** Đang dừng ở 00:01, kéo timeline tới 00:16 thì trạng thái báo "Seeked to 00:16." nhưng màn hình vẫn hiện khung 00:01 ([tc_seek_paused.png](report_assets/tc_seek_paused.png)).
- **Nguyên nhân:** Khung hình chỉ được lấy trong `captureFrameForDetectionLocked()`, hàm này chỉ chạy khi trạng thái là `.playing` ([HomeViewModel.swift:326](POC_CV/Presentation/Home/HomeViewModel.swift:326)). Khi seek với `autoplay == false` ([HomeViewModel.swift:284-287](POC_CV/Presentation/Home/HomeViewModel.swift:284)), code chỉ đổi trạng thái mà không lấy khung mới.
- **Hướng sửa:** Trong completion của `seek` khi không autoplay, lấy 1 pixel buffer tại `targetTime` (qua `AVPlayerItemVideoOutput` hoặc `AVAssetImageGenerator`) rồi `emitFrame(...)`.

### L-04 (Trung bình): Bỏ sót xe Toyota đen `30A-614.58` (00:23–00:24) (✅ ĐÃ SỬA, xem A0b)

**Trạng thái: ✅ ĐÃ SỬA.** Đọc đúng ở 3/3 lượt kiểm thử lại. Phần dưới là kết quả điều tra trước khi sửa.

Biển rõ, xe chiếm gần nửa khung hình, nhưng không hiển thị ở 2 lượt chạy đầu.

#### Cách điều tra

1. **Chạy offline từng khung hình:** biên dịch nguyên code `Service/Tracking/*.swift` của app thành công cụ dòng lệnh macOS. Chạy 3 model trên 1/3 số khung hình của đoạn 22,0–25,5 s (≈10 khung/giây) và ghi kết quả từng tầng: phát hiện xe, định vị biển số, OCR, regex.
2. **Log theo tầng trong app** (mức debug, subsystem `com.poccv.tracking`): tạo/xoá/seed lại track, gửi OCR, kết quả OCR, job biển số bị loại khỏi hàng đợi. Chạy lại toàn bộ video trên simulator và đối chiếu với ảnh chụp 1 ảnh/giây.

#### Kết quả chạy offline: model đọc được, nhưng chỉ trong khoảng ~0,4 giây

| Thời điểm (s) | Tầng 1: phát hiện xe | Tầng 2: định vị biển số | Tầng 3: OCR |
|---|---|---|---|
| 23,39 – 23,49 | ✅ Có (h = 576–623 px) | ❌ NONE: nửa đầu xe **bị bó đồ chơi của người bán hàng rong che** | (không chạy) |
| 23,59 – 23,89 | ✅ | ✅ conf 0,78–0,95 | ✅ **`30A-614.58`** ở 4/4 khung lấy mẫu |
| 23,99 | ✅ | ⚠️ biển bị cắt ở mép trái | ❌ `0A-614.58`, regex loại |
| ≥ 24,09 | Xe ra khỏi khung | | |

Như vậy **model không phải nguyên nhân**. Biển chỉ đọc được trong khoảng 23,55–23,95 s: trước đó bị che, sau đó xe (đi ngang, rất gần camera) ra khỏi mép trái.

#### Kết quả log trong app (lượt chạy có log)

| Thời gian thực | Sự kiện |
|---|---|
| t=23,42 | Tạo track `23FEE5D5` (lúc xe còn bị che) |
| t=23,56 | Gửi OCR cho `23FEE5D5`: **không đọc được** (biển bị che), track chuyển sang `.failed` và **không được thử lại lần nào** |
| t=23,66 | Hộp xe thay đổi đột ngột nên tạo track mới `5900E3C1` |
| t=23,82 | Gửi OCR cho `5900E3C1`; ~215 ms sau đọc đúng `30A-614.58` |
| ≈ t 24,0 – 24,5 | Nhãn hiện trên **đuôi xe khi xe đã ra mép trái** (ảnh 00:24), rồi track bị xoá vì rời khung |
| t=23,95 | Một track khác (`B2B12406`) OCR biển bị cắt ở mép, đọc thành `30A-614.5`; **regex chấp nhận là `30A6145`**, tức là đọc sai mà vẫn được coi là hợp lệ |

Lượt này nhãn có hiện nhưng quá muộn. Ở các lượt trước, ảnh chụp không bắt được nhãn. Kết quả phụ thuộc thời điểm detector và OCR chạy.

Minh chứng:
- Xe bị che ở 23,49 s: [l04_occluded_23.49s.png](report_assets/l04_occluded_23.49s.png)
- Biển đọc được ở 23,69 s: [l04_plate_23.69s.png](report_assets/l04_plate_23.69s.png)
- Biển bị cắt ở 23,99 s: [l04_plate_cut_23.99s.png](report_assets/l04_plate_cut_23.99s.png)
- Ảnh quét 00:20–00:27 (00:23: hộp Hyundai bám vào đồ chơi; 00:24: nhãn Camry trên đuôi xe): [l04_sweep_20-27s.png](report_assets/l04_sweep_20-27s.png)

#### Nguyên nhân gốc

1. **Cửa sổ đọc được rất ngắn (~0,4 s)**, do xe bị che rồi rời khung ngay sau đó. Đây là đặc thù của tình huống này.
2. **Độ trễ của pipeline ≈ 0,4–0,5 s** tính từ khung đầu tiên đọc được tới khi có nhãn: chờ lượt detector → tạo track → khung render kế tiếp mới gửi OCR → hàng đợi luân phiên detector/OCR → chạy OCR. Toàn bộ cửa sổ bị tiêu hết vào độ trễ. Số liệu đo trên simulator, nơi Core ML chạy CPU, không có Neural Engine; trên iPhone thật độ trễ sẽ thấp hơn.
3. **Lần OCR thất bại không bao giờ được thử lại sớm.** `TrackingEngine.scheduleOCRIfNeeded` chỉ cho thử lại khi hộp xe cao gấp 1,4 lần lần thử trước (576 px → cần > 806 px, tức tới ~23,95 s, khi biển đã bị cắt). Ở lượt có log, xe được "cứu" chỉ vì tình cờ tạo track mới. Nếu track cũ vẫn được giữ thì sẽ không đọc lại kịp.
4. **Biển bị cắt ở mép khung vẫn được OCR.** Biển bị cắt có thể cho ra chuỗi sai nhưng khớp regex (biển 4 số như `30V-4495` là hợp lệ, nên `30A-6145` cũng lọt qua).
5. **Độ tin cậy OCR luôn ≈ 0** (L-11 bên dưới), nên không thể dùng ngưỡng độ tin cậy để loại các lần đọc kém.

#### Đề xuất sửa (theo thứ tự ưu tiên)

1. **Thử lại OCR sau một khoảng ngắn** (ví dụ ≥ 150–200 ms hoặc ~5 khung) khi lần trước `.failed` hoặc không hợp lệ, không chỉ khi xe lớn gấp 1,4 lần. Giới hạn số lần thử cho mỗi track (ví dụ 5).
2. **Không OCR (hoặc không chấp nhận kết quả) khi crop biển số chạm mép khung hình**, để tránh đọc sai kiểu `30A-6145`.
3. **Sửa L-11** để có độ tin cậy thật, rồi đặt ngưỡng chấp nhận.
4. Giảm độ trễ: gửi OCR ngay khi tạo track cho xe đủ lớn (dùng luôn khung của lần detection), không chờ khung render kế tiếp. Ưu tiên job OCR của xe đang tiến sát mép khung.
5. Đo lại trên iPhone thật để biết độ trễ thực tế.

### L-11 (Trung bình, phát hiện khi điều tra L-04): Độ tin cậy OCR bị tính sai, luôn ≈ 0 (✅ ĐÃ SỬA, xem A0b)

- Đã kiểm chứng: output `[1,40,838]` của `latin_PP-OCRv5_mobile_rec` **đã là xác suất** (tổng mỗi bước thời gian = 1,0; giá trị lớn nhất 0,72). Hàm `decode` trong [LicensePlateRecognizer.swift](POC_CV/Service/Tracking/LicensePlateRecognizer.swift) lại áp softmax thêm một lần. Kết quả là độ tin cậy mỗi ký tự ≈ e^p / (837 + e^p) ≈ 0,003 với mọi biển, kể cả biển đọc rõ.
- Hệ quả: điều kiện `moreConfident` trong `VehiclePlateStore.store` không bao giờ đúng, và không thể lọc các lần đọc kém theo độ tin cậy.
- **Sửa:** dùng trực tiếp xác suất của lớp thắng (`bestScore`), bỏ bước softmax.

### L-12 (Thấp, quan sát sau khi sửa L-01): Hộp bám theo vật che khuất

- Ảnh 00:23 lượt chạy có log: hộp `30V-4495` của xe Hyundai **bám sang bó đồ chơi** đang che xe. Optical flow đi theo vật ở phía trước. Detector không xác nhận nên track sẽ hết hạn sau tối đa 5 lượt detector (khoảng 0,5–1 s), nhưng trong lúc đó nhãn hiển thị sai chỗ.
- **Hướng sửa:** chỉ hiển thị nhãn khi track được detector xác nhận gần đây (ví dụ `missedDetections == 0` hoặc ≤ 1), hoặc ẩn nhãn khi tracking confidence giảm mạnh.

### L-05 (Cần đo thêm): Footprint bộ nhớ ~0,93–0,97 GB trên simulator

- Không thấy rò rỉ (RSS không tăng dần), nhưng mức footprint cao. Cần đo bằng Instruments (Allocations + VM Tracker) trên iPhone thật, đặc biệt máy RAM 4 GB, để xác nhận commit "fix out of memory" đã đủ.

### L-06 (Thấp): README của module Tracking bị đóng gói vào app

- `POC_CV/Service/Tracking/README.md` được copy vào `POC_CV.app/README.md` do target dùng file-system synchronized group. Nên loại file này khỏi target membership.

### L-07 (Thấp): Warning khi build

- [HomeViewModel.swift:214](POC_CV/Presentation/Home/HomeViewModel.swift:214): `conformance of 'AnyHashable' to 'Sendable' is unavailable; this is an error in the Swift 6 language mode`. Sẽ thành lỗi khi chuyển sang Swift 6.

### L-08 (Thấp): Chưa có test tự động

- Không có test target. Các phần thuần logic, dễ viết unit test: `PlateValidator` (regex + format), `YOLODetectionParser`, `VisionGeometry` (đổi hệ toạ độ, IoU), CTC decode của `LicensePlateRecognizer`.

### L-09 (Thông tin cần xác nhận)

- **Bundle ID** là `com.one.oned.tcbsaleapp.qc`, giống ID của một app khác. Cần xác nhận có chủ ý hay không.
- **Giấy phép:** metadata của `yolo26n` và `license_nano_model` ghi **AGPL-3.0 (Ultralytics)**. Nếu đưa vào app phân phối thương mại, cần mua Ultralytics Enterprise License hoặc đánh giá pháp lý. PaddleOCR dùng Apache-2.0.
- **Tiền xử lý detector:** `YOLODetectionParser` scale riêng từng trục (`W/640`, `H/640`). Điều này cho thấy khung 16:9 đang bị **kéo giãn** về 640×640, trong khi Ultralytics train với **letterbox** (giữ tỉ lệ, thêm viền). Sự lệch này làm giảm độ chính xác. Xem thêm B5.4.

### L-10 (Cần đo thêm, phát sinh sau khi sửa L-01): CPU của tracking

- Sau khi sửa, Vision tracking chạy thật trên tối đa 10 xe ở 30 FPS (`trackingLevel = .accurate`). CPU trên simulator tăng từ 100–134% lên 376–538%.
- Cần đo trên iPhone thật bằng Instruments (Time Profiler, Energy Log) và theo dõi trạng thái nhiệt. Nếu quá cao thì giảm tải theo các hướng ở A0.

## A7. Việc cần làm trước lần nghiệm thu tiếp theo

1. ~~Sửa **L-01** và **L-02**, rồi chạy lại TC-05 và TC-15.~~ ✅ Đã xong: 0 lỗi tracker, không còn hộp ma (A0).
2. ~~Sửa **L-03**, chạy lại TC-10.~~ ✅ Đã xong (A0).
3. ~~Thêm log theo tầng, điều tra và sửa **L-04**, **L-11**.~~ ✅ Đã xong (A0b). Còn lại: L-12 (hộp bám vật che), và bỏ phiếu qua nhiều lần đọc để giảm đọc sai.
4. Nghiệm thu lại trên **iPhone thật**: đo FPS thực tế, độ trễ từng model bằng Core ML Performance Report của Xcode, bộ nhớ bằng Instruments, và **CPU của tracking (L-10)**.
5. Bổ sung thêm video thử: ban đêm, mưa, ngược sáng, biển 2 dòng, xe máy chạy cùng chiều (thấy biển sau).

> **Fine-tune model (Phần B) không sửa được L-01 → L-03** (đã sửa trong code, xem A0). Với video thử hiện tại, model đã đọc đúng 5/6 biển và không đọc sai lần nào. Fine-tune cần thiết để mở rộng sang dữ liệu thực tế đa dạng hơn (biển 2 dòng, ban đêm, góc nghiêng, xe máy…).

---

# PHẦN B – HƯỚNG DẪN GÁN NHÃN DỮ LIỆU & FINE-TUNE MODEL TRÊN GOOGLE COLAB

## B1. Pipeline hiện tại và "hợp đồng" input/output app đang chờ

App chạy 3 model Core ML nối tiếp nhau (xem `Service/Tracking/README.md`). Thông số dưới đây đọc trực tiếp từ metadata của các model trong bundle. **Model fine-tune xong phải giữ đúng các thông số này** thì mới thay file được mà không phải sửa code.

| | (1) Phát hiện xe | (2) Định vị biển số | (3) Đọc ký tự (OCR) |
|---|---|---|---|
| File trong app | `Assets/coreml/yolo26n.mlpackage` | `Assets/coreml/license_nano_model.mlpackage` | `Assets/coreml/latin_PP-OCRv5_mobile_rec.mlpackage` + `ppocrv5_latin_dict.txt` |
| Kiến trúc | Ultralytics YOLO26n (end2end, không cần NMS) | Ultralytics YOLO26n (end2end) | PaddleOCR PP-OCRv5 mobile rec (latin), CTC |
| Đang train trên | COCO 80 lớp (chưa fine-tune) | `/content/dataset2/data.yaml`, 1 lớp `VietNamCarLicenseTest` (đã train trên Colab) | Pretrained gốc của PaddleOCR (chưa fine-tune) |
| Input | Ảnh `image` RGB 640×640 | Ảnh `image` RGB 320×320 = **ảnh crop chiếc xe** (nới 4% mỗi cạnh) | Tensor `x` `[1,3,48,320]` float32, RGB, chuẩn hoá `(p/255−0.5)/0.5`, resize giữ tỉ lệ theo chiều cao 48, **pad 0 bên phải** đến rộng 320 |
| Output | `[1,300,6]` = `[x1,y1,x2,y2,score,class]` | `[1,300,6]` | `[1,40,838]`: 40 bước thời gian × 838 lớp (blank + 836 ký tự của dict + dấu cách) |
| Ngưỡng trong app | conf ≥ 0,35, tối đa 20 xe | conf ≥ 0,30, tối đa 5 biển | Biển crop từ ảnh gốc, nới 8%; kết quả phải khớp regex `^[0-9]{2}([A-Z]{1,2}\|[A-Z][0-9])[0-9]{4,5}$` sau khi bỏ `-`, `.`, khoảng trắng |
| Xuất CoreML | ultralytics 8.4.90, coremltools 9.0, `batch=1`, `quantize=16` (FP16), `nms=False`, `dynamic=False` | như cột (1), `imgsz=320` | coremltools 9.0, từ TorchScript (torch 2.7.0), mlprogram FP16, iOS 15 |

**Thứ tự ưu tiên fine-tune đề xuất:**

1. **(2) Định vị biển số**: đã có pipeline Colab, chỉ cần thêm dữ liệu đa dạng, nhất là biển 2 dòng, biển vàng/xanh/đỏ, ban đêm.
2. **(3) OCR**: tăng độ đúng cho font biển Việt Nam và các cặp ký tự dễ nhầm (0/D, 8/B, 5/S, 2/Z, 6/G, 1/7).
3. **(1) Phát hiện xe**: tuỳ chọn. Bản COCO đã phát hiện ô tô khá tốt. Chỉ cần fine-tune nếu muốn tăng độ chính xác với xe máy đông đúc hoặc rút gọn về 4 lớp xe.

## B2. Thu thập & chuẩn bị dữ liệu

### B2.1 Nguồn dữ liệu

- **Video tự quay** ở bối cảnh triển khai thật: cùng loại camera, độ cao, góc đặt. Đây là nguồn có giá trị nhất.
- Bao phủ đủ điều kiện: sáng/trưa/chiều/tối, mưa, ngược sáng, đèn pha chói; biển 1 dòng và 2 dòng; biển trắng (cá nhân), vàng (kinh doanh vận tải), xanh (cơ quan nhà nước), đỏ (quân đội); biển bẩn, mờ, nghiêng.
- Dataset công khai (tìm trên Roboflow Universe / Kaggle với từ khoá "vietnam license plate"). **Kiểm tra giấy phép** từng dataset trước khi dùng cho sản phẩm.

### B2.2 Bảo vệ dữ liệu cá nhân

Biển số và khuôn mặt là **dữ liệu cá nhân**. Lưu trên Drive/kho được phân quyền, không chia sẻ link công khai, và tuân thủ quy định hiện hành (Nghị định 13/2023/NĐ-CP và Luật Bảo vệ dữ liệu cá nhân). Nên làm mờ khuôn mặt nếu không cần cho mục đích train.

### B2.3 Cấu trúc thư mục trên Google Drive

```text
MyDrive/poc_cv/
├── raw_videos/                 # video gốc (.mp4/.mov)
├── frames/<video_id>/          # khung hình trích ra
├── datasets/
│   ├── vehicles/               # (1) YOLO: images/{train,val,test}, labels/{train,val,test}, data.yaml
│   ├── plates/                 # (2) YOLO trên ảnh crop xe
│   └── ocr/                    # (3) images/ + rec_train.txt, rec_val.txt, rec_test.txt
├── weights/                    # .pt / .pdparams các phiên bản
├── runs/                       # log & checkpoint khi train (lưu thẳng lên Drive)
└── exports/                    # .mlpackage đã xuất, kèm file ghi chú phiên bản
```

### B2.4 Trích khung hình từ video (chạy trên Colab)

```python
from google.colab import drive
drive.mount('/content/drive')
ROOT = '/content/drive/MyDrive/poc_cv'

import pathlib, subprocess
for video in pathlib.Path(f'{ROOT}/raw_videos').glob('*'):
    if video.suffix.lower() not in {'.mp4', '.mov'}:
        continue
    out = pathlib.Path(f'{ROOT}/frames/{video.stem}')
    out.mkdir(parents=True, exist_ok=True)
    # 3 khung/giây là đủ: lấy dày hơn chỉ tạo ảnh gần trùng nhau
    subprocess.run(['ffmpeg', '-loglevel', 'error', '-i', str(video),
                    '-vf', 'fps=3', '-q:v', '2', f'{out}/{video.stem}_%06d.jpg'], check=True)
```

> **Chia train/val/test theo VIDEO (hoặc theo ngày/địa điểm), không chia theo khung hình.** Nếu cùng một chiếc xe xuất hiện ở cả train và test, chỉ số đánh giá sẽ cao giả tạo. Tỉ lệ gợi ý: 80/10/10.

### B2.5 Khối lượng dữ liệu tham khảo (điểm khởi đầu)

| Model | Số ảnh gợi ý | Ghi chú |
|---|---|---|
| (1) Phát hiện xe | 2.000 – 5.000 khung hình | Có đủ các lớp, ngày/đêm |
| (2) Định vị biển số | 1.500 – 3.000 ảnh crop xe | ≥ 30% là biển 2 dòng nếu cần đọc xe máy |
| (3) OCR | 3.000 – 10.000 ảnh dòng chữ, từ ≥ 1.000 biển **khác nhau** | Một biển xuất hiện ở nhiều khung chỉ nên giữ vài ảnh |

## B3. Công cụ gán nhãn

| Mục đích | Công cụ khuyên dùng | Định dạng xuất |
|---|---|---|
| Hộp bao xe & biển số | **CVAT** (cvat.ai hoặc tự host bằng Docker) | *Ultralytics YOLO Detection* (bản CVAT cũ: *YOLO 1.1*) |
| Hộp bao (thay thế) | Label Studio, Roboflow Annotate | YOLO |
| Nội dung chữ trên biển | **PPOCRLabel** (đi kèm PaddleOCR) hoặc Label Studio (template OCR) | `đường_dẫn_ảnh<TAB>nhãn` |

**Gán nhãn trước bằng model (pre-label)** giúp giảm 50–80% thời gian. Cho model hiện tại dự đoán trước, rồi người gán chỉ sửa và bổ sung. Script ở B4.3 và B6.2.

## B4. Gán nhãn cho model (1): Phát hiện xe

### B4.1 Danh sách lớp

| id | Tên | Bao gồm |
|---|---|---|
| 0 | `car` | Ô tô con, taxi, SUV, MPV, bán tải |
| 1 | `motorcycle` | Xe máy, xe tay ga, xe máy điện. **Hộp bao cả người lái + xe** |
| 2 | `bus` | Xe buýt, xe khách |
| 3 | `truck` | Xe tải, container, xe chuyên dụng |

> Nếu đổi sang 4 lớp này thì sau khi thay model phải sửa `VehicleDetector.Constants.allowedClassIndices` thành `[0, 1, 2, 3]` (hoặc `nil`). Model COCO hiện tại dùng chỉ số `2, 3, 5, 7`.

### B4.2 Quy tắc vẽ hộp

1. Hộp **sát mép phần nhìn thấy** của xe: không chừa nền, không "đoán" phần bị che.
2. Xe bị cắt ở mép khung hình: **vẫn gán**, hộp tới mép ảnh.
3. Xe bị che: gán nếu còn nhìn thấy ≥ ~30% và vẫn nhận ra là xe.
4. **Gán tất cả** xe nhận ra được, kể cả xe nhỏ ở xa (≥ ~10 px). Xe bị bỏ sót sẽ bị model học thành "nền" và làm giảm recall. Nếu quyết định bỏ xe quá nhỏ thì áp dụng **nhất quán** cho toàn bộ dataset.
5. Không gán: xe trên biển quảng cáo/màn hình, bóng phản chiếu trên kính, xe đồ chơi.
6. Xe chở hàng cồng kềnh: hộp bao cả hàng hoá gắn trên xe.

### B4.3 Script pre-label bằng YOLO COCO

```python
!pip -q install "ultralytics==8.4.90"
from ultralytics import YOLO
import pathlib

COCO_TO_OURS = {2: 0, 3: 1, 5: 2, 7: 3}          # car, motorcycle, bus, truck
model = YOLO('yolo26n.pt')                          # bản COCO gốc

src = pathlib.Path(f'{ROOT}/frames')
dst = pathlib.Path(f'{ROOT}/prelabel/vehicles')
(dst / 'images').mkdir(parents=True, exist_ok=True)
(dst / 'labels').mkdir(parents=True, exist_ok=True)

for img in sorted(src.rglob('*.jpg')):
    r = model.predict(str(img), conf=0.25, classes=list(COCO_TO_OURS), verbose=False)[0]
    lines = [f'{COCO_TO_OURS[int(c)]} {x:.6f} {y:.6f} {w:.6f} {h:.6f}'
             for (x, y, w, h), c in zip(r.boxes.xywhn.tolist(), r.boxes.cls.tolist())]
    (dst / 'labels' / f'{img.stem}.txt').write_text('\n'.join(lines))
    (dst / 'images' / img.name).write_bytes(img.read_bytes())
# Nén thư mục dst cùng data.yaml rồi import vào CVAT để người gán sửa lại
```

### B4.4 Định dạng nhãn YOLO

Mỗi ảnh có một file `.txt` cùng tên. Mỗi dòng là một đối tượng, toạ độ chuẩn hoá về 0–1:

```text
<class_id> <x_center> <y_center> <width> <height>
0 0.512345 0.431200 0.220000 0.310000
```

## B5. Gán nhãn cho model (2): Định vị biển số

### B5.1 Quan trọng: gán trên ảnh crop xe, không gán trên toàn khung hình

Khi chạy, app đưa vào model này **ảnh crop của từng chiếc xe** (nới 4% mỗi cạnh, `vehiclePadding = 0.04`), resize về 320×320. Dữ liệu train phải cùng phân phối đó, nếu không biển số sẽ "nhỏ" hơn nhiều so với lúc chạy thật.

Script tạo ảnh crop xe từ nhãn xe đã duyệt ở B4:

```python
from PIL import Image
import pathlib

PAD = 0.04            # trùng HierarchicalDetectionPipeline.Constants.vehiclePadding
MIN_H = 64            # app chỉ OCR xe cao >= 64 px (và >= 10% khung): crop nhỏ hơn không dùng tới

def crop_vehicles(split):
    img_dir = pathlib.Path(f'{ROOT}/datasets/vehicles/images/{split}')
    lbl_dir = pathlib.Path(f'{ROOT}/datasets/vehicles/labels/{split}')
    out_dir = pathlib.Path(f'{ROOT}/datasets/plates_raw/{split}')
    out_dir.mkdir(parents=True, exist_ok=True)
    for img_path in sorted(img_dir.glob('*.jpg')):
        lbl = lbl_dir / f'{img_path.stem}.txt'
        if not lbl.exists():
            continue
        im = Image.open(img_path).convert('RGB')
        W, H = im.size
        for i, line in enumerate(lbl.read_text().splitlines()):
            c, cx, cy, w, h = map(float, line.split())
            x1, y1 = (cx - w / 2) * W, (cy - h / 2) * H
            x2, y2 = (cx + w / 2) * W, (cy + h / 2) * H
            dx, dy = (x2 - x1) * PAD, (y2 - y1) * PAD
            box = (max(0, x1 - dx), max(0, y1 - dy), min(W, x2 + dx), min(H, y2 + dy))
            if box[3] - box[1] < MIN_H:
                continue
            im.crop(tuple(map(int, box))).save(out_dir / f'{img_path.stem}_v{i}.jpg', quality=95)

for s in ['train', 'val', 'test']:
    crop_vehicles(s)
```

### B5.2 Quy tắc gán nhãn biển số

- **1 lớp duy nhất** (`id 0`, ví dụ `license_plate`), để giữ tương thích với app. App không đọc tên lớp.
- Hộp **sát viền ngoài của tấm biển** (gồm cả viền kim loại), không lấy khung biển trang trí hay ốc vít.
- **Biển 2 dòng** (xe máy, ô tô biển vuông): **một hộp bao cả 2 dòng**.
- Biển nghiêng: vẽ hộp thẳng (axis-aligned) bao trọn 4 góc biển.
- Biển mờ hoặc không đọc được: **vẫn gán hộp** (detector cần học cả trường hợp này), nhưng **không** đưa vào tập OCR.
- Gán tất cả màu biển: trắng, vàng, xanh, đỏ, biển tạm.
- Ảnh crop xe không thấy biển (xe quay ngang, biển bị che): giữ lại với **file nhãn rỗng**. Đây là mẫu âm, giúp giảm phát hiện nhầm.

### B5.3 Pre-label

Nếu còn file `best.pt` của lần train `license_nano_model` trước (đã train trên Colab với `/content/dataset2`), dùng nó để pre-label giống B4.3 (`classes=None`, `imgsz=320`). **Từ nay nên lưu mọi `best.pt` vào `MyDrive/poc_cv/weights/`**, vì app chỉ chứa `.mlpackage` nên không lấy lại được trọng số PyTorch từ đó.

### B5.4 Lưu ý về letterbox và kéo giãn

Ultralytics train với letterbox (giữ tỉ lệ). Phía app, theo cách `YOLODetectionParser` scale toạ độ, ảnh đầu vào đang bị kéo giãn về hình vuông. Với model (2), ảnh crop xe thường gần vuông nên ảnh hưởng nhỏ. Với model (1), khung 16:9 bị nén ngang đáng kể. Khuyến nghị **sửa app sang letterbox** (resize giữ tỉ lệ, thêm viền xám 114, rồi trừ offset khi map ngược toạ độ). Đây là thay đổi phía code, nằm ngoài phạm vi fine-tune.

## B6. Gán nhãn cho model (3): OCR ký tự biển số

### B6.1 Tạo ảnh crop biển số

Cắt từ **ảnh crop xe độ phân giải gốc** (không dùng ảnh đã resize 320), **nới 8% mỗi cạnh** (trùng `platePadding = 0.08` của app), dựa trên nhãn biển số đã duyệt ở B5.

**Biển 2 dòng:** model PP-OCR rec chỉ đọc **1 dòng**. Cần:

1. Tách mỗi biển 2 dòng thành **2 ảnh** (nửa trên, nửa dưới, có thể chồng lấn 5–10%) và gán nhãn riêng từng dòng.
2. **Phía app** cũng phải tách tương tự trước khi OCR (ví dụ khi tỉ lệ rộng/cao của biển < ~2,0), rồi ghép kết quả "dòng trên + dòng dưới". *Code hiện tại chưa làm việc này*, nên biển 2 dòng (xe máy, biển vuông) sẽ đọc kém cho tới khi bổ sung.

### B6.2 Pre-label nội dung chữ bằng PaddleOCR (API 3.x)

```python
!pip -q install paddleocr paddlepaddle-gpu   # chọn đúng bản paddlepaddle-gpu theo CUDA của Colab (xem paddlepaddle.org.cn)
from paddleocr import TextRecognition
rec = TextRecognition(model_name='latin_PP-OCRv5_mobile_rec')

import pathlib
crops = sorted(pathlib.Path(f'{ROOT}/datasets/ocr/images').glob('*.jpg'))
with open(f'{ROOT}/datasets/ocr/prelabel.txt', 'w') as f:
    for p in crops:
        res = rec.predict(input=str(p))[0]
        f.write(f'images/{p.name}\t{res["rec_text"]}\n')
# Mở prelabel.txt bằng PPOCRLabel/Label Studio để người gán sửa lại từng dòng
```

### B6.3 Quy tắc ghi nhãn chữ

1. Chép **đúng các ký tự in trên biển**, **viết HOA**, giữ dấu `-` và `.` như trên biển, **không thêm khoảng trắng**. Ví dụ: `30A-612.35`, `30V-4495`; biển 2 dòng: `29-B1` (dòng trên) và `123.45` (dòng dưới).
2. Dựa vào **vị trí** để phân biệt ký tự dễ nhầm. Với biển 1 dòng, **2 ký tự đầu luôn là số** (mã tỉnh) và **ký tự thứ 3 là chữ cái** (seri), khớp với regex của `PlateValidator`. Các cặp hay nhầm: `0/D`, `8/B`, `5/S`, `2/Z`, `6/G`, `1/7`.
3. **Không đoán.** Ký tự nào không đọc chắc chắn thì loại cả ảnh khỏi tập OCR.
4. **Không lật ngang (flip)** ảnh OCR khi augment.
5. Nhãn chỉ dùng ký tự có trong `ppocrv5_latin_dict.txt` (chữ số, A–Z, `-`, `.` đều có sẵn).

### B6.4 Định dạng nhãn OCR (PaddleOCR)

`rec_train.txt` / `rec_val.txt` / `rec_test.txt`: mỗi dòng là `đường_dẫn_tương_đối<TAB>nhãn`.

```text
images/cam01_000123_v0_p0.jpg	30A-612.35
images/cam02_000456_v1_p0_top.jpg	29-B1
images/cam02_000456_v1_p0_bot.jpg	123.45
```

## B7. Kiểm soát chất lượng nhãn (QA)

1. **Hai vai trò:** người gán và người duyệt. Duyệt **100%** tập val/test và ít nhất **10%** tập train (chọn ngẫu nhiên). Ghi lại tỉ lệ lỗi; nếu > 5% thì duyệt lại toàn bộ lô.
2. Script kiểm tra tự động trước khi train:

```python
import pathlib, re, collections

def check_yolo(root, nc):
    stats, problems = collections.Counter(), []
    for lbl in pathlib.Path(root).rglob('labels/*/*.txt'):
        for n, line in enumerate(lbl.read_text().splitlines(), 1):
            parts = line.split()
            if len(parts) != 5:
                problems.append((lbl, n, 'sai số cột')); continue
            c, *xywh = parts
            if not (0 <= int(c) < nc):
                problems.append((lbl, n, 'class ngoài phạm vi'))
            if any(not (0 <= float(v) <= 1) for v in xywh):
                problems.append((lbl, n, 'toạ độ ngoài [0,1]'))
            if float(xywh[2]) * float(xywh[3]) < 1e-5:
                problems.append((lbl, n, 'hộp quá nhỏ'))
            stats[int(c)] += 1
    print('Số hộp theo lớp:', dict(stats)); print('Lỗi:', len(problems)); return problems

PLATE_RE = re.compile(r'^[0-9]{2}([A-Z]{1,2}|[A-Z][0-9])[0-9]{4,5}$')   # giống PlateValidator
def check_ocr(label_file):
    bad = []
    for line in open(label_file, encoding='utf-8'):
        path, text = line.rstrip('\n').split('\t')
        if text != text.upper() or ' ' in text:
            bad.append((path, text, 'phải viết HOA, không khoảng trắng'))
    print(label_file, '-> lỗi:', len(bad)); return bad
# Với biển 1 dòng: ghép lại, bỏ '-' và '.', rồi kiểm tra bằng PLATE_RE trước khi tách dòng
```

3. Vẽ lại hộp lên ảnh (dùng `ultralytics.utils.plotting` hoặc OpenCV) và lướt xem nhanh các lô mới.
4. Theo dõi phân bố: số mẫu theo lớp, ngày/đêm, biển 1 dòng/2 dòng, màu biển.

## B8. Thiết lập Google Colab

1. **Runtime → Change runtime type → GPU** (T4 với bản miễn phí; L4/A100 với Colab Pro).
2. Ô đầu tiên của notebook:

```python
!nvidia-smi
from google.colab import drive
drive.mount('/content/drive')
ROOT = '/content/drive/MyDrive/poc_cv'

# Cùng phiên bản đã dùng để xuất model hiện tại (đọc từ metadata .mlpackage)
!pip -q install "ultralytics==8.4.90" "coremltools==9.0"

# Copy dataset từ Drive về đĩa local của Colab: đọc từ Drive trong lúc train rất chậm
!rsync -a --info=progress2 "$ROOT/datasets/vehicles/" /content/vehicles/
```

3. **Lưu checkpoint thẳng lên Drive** (`project=f'{ROOT}/runs'`) để không mất khi phiên Colab bị ngắt. Bản miễn phí giới hạn thời gian phiên và tự ngắt khi không hoạt động.
4. Bị ngắt giữa chừng thì tiếp tục bằng: `YOLO(f'{ROOT}/runs/<tên>/weights/last.pt').train(resume=True)`.

## B9. Fine-tune model (1) Phát hiện xe

```python
# /content/vehicles/data.yaml
DATA_YAML = """
path: /content/vehicles
train: images/train
val: images/val
test: images/test
names:
  0: car
  1: motorcycle
  2: bus
  3: truck
"""
open('/content/vehicles/data.yaml', 'w').write(DATA_YAML)

from ultralytics import YOLO
model = YOLO('yolo26n.pt')                 # khởi tạo từ trọng số COCO
model.train(
    data='/content/vehicles/data.yaml',
    imgsz=640,                             # PHẢI trùng input 640x640 của app
    epochs=100, patience=20,               # dừng sớm nếu 20 epoch không cải thiện
    batch=-1,                              # auto-batch theo VRAM
    cos_lr=True, close_mosaic=10, seed=0,
    workers=2,
    project=f'{ROOT}/runs', name='vehicles_v1',
)

# Đánh giá trên tập test độc lập
best = YOLO(f'{ROOT}/runs/vehicles_v1/weights/best.pt')
m = best.val(data='/content/vehicles/data.yaml', split='test', imgsz=640)
print('mAP50 =', m.box.map50, ' mAP50-95 =', m.box.map)
```

Đọc kết quả trong `runs/vehicles_v1/`: `results.png` (đường loss/mAP), `confusion_matrix.png`, `val_batch*_pred.jpg`. Nếu val loss tăng trong khi train loss giảm thì đang **overfit**: thêm dữ liệu, giảm epoch, hoặc tăng augment.

**Xuất Core ML** (khớp cấu hình model hiện tại):

```python
best.export(format='coreml', imgsz=640, nms=False, quantize=16, batch=1, dynamic=False)
# Nếu bản ultralytics không nhận `quantize`, dùng half=True thay thế.
# Kết quả: best.mlpackage -> ĐỔI TÊN thành yolo26n.mlpackage (app nạp model theo tên)
!cp -r "$ROOT/runs/vehicles_v1/weights/best.mlpackage" "$ROOT/exports/yolo26n.mlpackage"
```

## B10. Fine-tune model (2) Định vị biển số

```python
PLATE_YAML = """
path: /content/plates
train: images/train
val: images/val
test: images/test
names:
  0: license_plate
"""
!rsync -a "$ROOT/datasets/plates/" /content/plates/
open('/content/plates/data.yaml', 'w').write(PLATE_YAML)

from ultralytics import YOLO
init = f'{ROOT}/weights/license_nano_best.pt'   # trọng số lần train trước nếu còn; nếu không: 'yolo26n.pt'
model = YOLO(init)
model.train(
    data='/content/plates/data.yaml',
    imgsz=320,                               # PHẢI trùng input 320x320 của app
    epochs=150, patience=30, batch=-1,
    degrees=5, shear=2, perspective=0.0005,  # biển hơi nghiêng/phối cảnh
    hsv_v=0.5,                               # đa dạng độ sáng (ngày/đêm, chói)
    project=f'{ROOT}/runs', name='plates_v1',
)
best = YOLO(f'{ROOT}/runs/plates_v1/weights/best.pt')
m = best.val(data='/content/plates/data.yaml', split='test', imgsz=320)
print('mAP50 =', m.box.map50, ' recall =', m.box.mr)

best.export(format='coreml', imgsz=320, nms=False, quantize=16, batch=1, dynamic=False)
!cp -r "$ROOT/runs/plates_v1/weights/best.mlpackage" "$ROOT/exports/license_nano_model.mlpackage"
!cp "$ROOT/runs/plates_v1/weights/best.pt" "$ROOT/weights/license_nano_best.pt"   # giữ lại cho lần sau
```

Với detector biển số, **recall quan trọng hơn precision**: biển bị bỏ sót thì không bao giờ được đọc, còn phát hiện nhầm sẽ bị OCR + regex lọc lại. Có thể giữ ngưỡng 0,30 trong app.

## B11. Fine-tune model (3) OCR PP-OCRv5 (PaddleOCR)

### B11.1 Cài đặt

```bash
# Chọn đúng bản paddlepaddle-gpu khớp CUDA của Colab theo hướng dẫn trên paddlepaddle.org.cn
!pip -q install paddlepaddle-gpu
!git clone https://github.com/PaddlePaddle/PaddleOCR.git
%cd /content/PaddleOCR
!pip -q install -r requirements.txt
!rsync -a "$ROOT/datasets/ocr/" /content/ocr/
!cp "$ROOT/ppocrv5_latin_dict.txt" /content/ocr/   # CHÍNH file trong app: POC_CV/Assets/ppocrv5_latin_dict.txt
```

Tải **pretrained model (bản train, file `.pdparams`)** của `latin_PP-OCRv5_mobile_rec` từ trang danh sách model của PaddleOCR, đặt vào `/content/PaddleOCR/pretrain/`. Không dùng bản *inference* để fine-tune.

### B11.2 Train

Dùng file config của model trong thư mục `configs/rec/PP-OCRv5/` (ví dụ `multi_language/latin_PP-OCRv5_mobile_rec.yml`; tên có thể khác theo phiên bản PaddleOCR, kiểm tra bằng `!ls configs/rec/PP-OCRv5 -R`). Ghi đè tham số bằng `-o` thay vì sửa file:

```bash
!python tools/train.py -c configs/rec/PP-OCRv5/multi_language/latin_PP-OCRv5_mobile_rec.yml -o \
  Global.pretrained_model=./pretrain/latin_PP-OCRv5_mobile_rec_pretrained.pdparams \
  Global.character_dict_path=/content/ocr/ppocrv5_latin_dict.txt \
  Global.use_space_char=True \
  Global.epoch_num=50 \
  Global.eval_batch_step="[0,500]" \
  Global.save_model_dir=$ROOT/runs/ocr_v1 \
  Optimizer.lr.learning_rate=0.0001 \
  Train.dataset.data_dir=/content/ocr \
  Train.dataset.label_file_list="['/content/ocr/rec_train.txt']" \
  Train.loader.batch_size_per_card=64 \
  Eval.dataset.data_dir=/content/ocr \
  Eval.dataset.label_file_list="['/content/ocr/rec_val.txt']"
```

Các điểm **bắt buộc giữ** để app không phải sửa:

- `character_dict_path` = đúng file `ppocrv5_latin_dict.txt` của app, và `use_space_char=True`. Khi đó output vẫn là **838 lớp** (blank + 836 + space), khớp với cách app dựng bảng ký tự `[""] + dict + [" "]`.
- Ảnh input cao **48**, rộng tối đa **320**.
- Learning rate **nhỏ** (khoảng 1/10 mặc định) vì đây là fine-tune, tránh "quên" kiến thức gốc.

*Tuỳ chọn:* dùng dict rút gọn chỉ gồm `0-9`, `A-Z`, `-`, `.` để model nhỏ và nhanh hơn. Khi đó output đổi thành `[1,40,N+2]` và phải thay luôn `ppocrv5_latin_dict.txt` trong app bằng dict mới. Code decode của app tự đọc số lớp từ output nên không phải sửa thêm.

### B11.3 Đánh giá & xuất inference

```bash
!python tools/eval.py -c configs/rec/PP-OCRv5/multi_language/latin_PP-OCRv5_mobile_rec.yml -o \
  Global.checkpoints=$ROOT/runs/ocr_v1/best_accuracy \
  Global.character_dict_path=/content/ocr/ppocrv5_latin_dict.txt Global.use_space_char=True \
  Eval.dataset.data_dir=/content/ocr Eval.dataset.label_file_list="['/content/ocr/rec_test.txt']"
# Theo dõi: acc (khớp chính xác cả chuỗi) và norm_edit_dis

!python tools/export_model.py -c configs/rec/PP-OCRv5/multi_language/latin_PP-OCRv5_mobile_rec.yml -o \
  Global.pretrained_model=$ROOT/runs/ocr_v1/best_accuracy \
  Global.character_dict_path=/content/ocr/ppocrv5_latin_dict.txt Global.use_space_char=True \
  Global.save_inference_dir=/content/ocr_infer
```

### B11.4 Chuyển sang Core ML

Model hiện tại trong app được convert từ **TorchScript** (torch 2.7.0, coremltools 9.0). **Nếu còn script/notebook convert lần trước thì dùng lại nó**, chỉ thay trọng số. Nếu không, có thể đi theo đường Paddle → ONNX → PyTorch → Core ML:

```bash
!pip -q install paddle2onnx onnx onnxruntime onnx2torch "torch==2.7.0" "coremltools==9.0"
# Paddle 3.x xuất inference.json (định dạng PIR); bản cũ là inference.pdmodel
!paddle2onnx --model_dir /content/ocr_infer --model_filename inference.json \
  --params_filename inference.pdiparams --save_file /content/rec.onnx --opset_version 14
```

```python
import onnx, torch, numpy as np, coremltools as ct
from onnx2torch import convert

torch_model = convert(onnx.load('/content/rec.onnx')).eval()
example = torch.zeros(1, 3, 48, 320)
traced = torch.jit.trace(torch_model, example)

mlmodel = ct.convert(
    traced,
    inputs=[ct.TensorType(name='x', shape=(1, 3, 48, 320))],   # tên input 'x' như app đang dùng
    convert_to='mlprogram',
    compute_precision=ct.precision.FLOAT16,
    minimum_deployment_target=ct.target.iOS15,
)
mlmodel.short_description = 'PaddleOCR latin PP-OCRv5 rec, fine-tuned VN license plates'
mlmodel.save(f'{ROOT}/exports/latin_PP-OCRv5_mobile_rec.mlpackage')

# Kiểm tra output phải là [1, 40, 838]
import onnxruntime as ort
sess = ort.InferenceSession('/content/rec.onnx')
out = sess.run(None, {sess.get_inputs()[0].name: example.numpy()})[0]
print(out.shape)
```

Nếu `onnx2torch` báo không hỗ trợ op nào đó, có thể dùng bản PyTorch dựng lại kiến trúc PP-OCR (ví dụ dự án cộng đồng PaddleOCR2Pytorch) rồi nạp trọng số đã chuyển, sau đó `torch.jit.trace` và `ct.convert` như trên.

**Bắt buộc kiểm chứng tương đương** trên Mac (coremltools chỉ chạy `predict` được trên macOS): lấy 50–100 ảnh test, tiền xử lý **giống hệt app** (RGB, resize cao 48 giữ tỉ lệ, chuẩn hoá `(p/255−0.5)/0.5`, pad 0 bên phải đến 320), so chuỗi CTC-decode giữa Paddle, ONNX và Core ML. Kết quả phải trùng ≥ 99%.

## B12. Đưa model mới vào app

1. Thay file trong `POC_CV/Assets/coreml/`, **giữ nguyên tên**: `yolo26n.mlpackage`, `license_nano_model.mlpackage`, `latin_PP-OCRv5_mobile_rec.mlpackage`. App nạp model theo `Constants.modelName`; tên input/output được đọc động nên tên `var_xxxx` thay đổi không ảnh hưởng.
2. Nếu đổi danh sách lớp xe thì cập nhật `VehicleDetector.Constants.allowedClassIndices`.
3. Nếu đổi dict OCR thì thay `POC_CV/Assets/ppocrv5_latin_dict.txt`.
4. Mở từng `.mlpackage` trong Xcode: tab *Preview* để thử nhanh ảnh, tab *Performance* để xem độ trễ và phần cứng chạy (CPU/GPU/ANE) **trên iPhone thật**.
5. Build và chạy lại toàn bộ test case ở Phần A. So sánh bảng A4 trước và sau.
6. **Quản lý phiên bản model:** mỗi lần xuất, ghi file `exports/<model>_vN.md` gồm: phiên bản dataset (số ảnh, ngày chốt), tham số train, mAP/acc trên test, ngày xuất, commit app dùng để nghiệm thu.

## B13. Ngưỡng chấp nhận đề xuất cho model sau fine-tune

| Model | Chỉ số (trên tập test độc lập) | Ngưỡng đề xuất |
|---|---|---|
| (1) Phát hiện xe | mAP50 | ≥ 0,85 |
| (2) Định vị biển số | mAP50 / Recall | ≥ 0,95 / ≥ 0,95 |
| (3) OCR | Độ chính xác khớp nguyên chuỗi | ≥ 95% |
| End-to-end trên app (video thật) | Tỉ lệ xe ô tô đủ lớn được đọc đúng / tỉ lệ đọc sai | ≥ 90% / ≤ 2% |

---

## Phụ lục: Minh chứng

| File | Nội dung |
|---|---|
| [report_assets/sweep_00-17s.png](report_assets/sweep_00-17s.png) | Quét 1 ảnh/giây, 00:03–00:17 |
| [report_assets/sweep_18-27s.png](report_assets/sweep_18-27s.png) | Quét 1 ảnh/giây, 00:18–00:27 |
| [report_assets/run1_00-16s.png](report_assets/run1_00-16s.png) | Lượt 1: không có nhãn khi xe còn nhỏ (dưới ngưỡng OCR) |
| [report_assets/run1_00-20s.png](report_assets/run1_00-20s.png) | Lượt 1: `30A-613.29` đọc đúng |
| [report_assets/run1_00-22s.png](report_assets/run1_00-22s.png) | Lượt 1: `30V-4495` đọc đúng, hộp lệch phải |
| [report_assets/tc_paused.png](report_assets/tc_paused.png) | TC-06: Pause |
| [report_assets/tc_seek_paused.png](report_assets/tc_seek_paused.png) | TC-10 / L-03: tua khi pause, hình không đổi |
| [report_assets/tc_completed.png](report_assets/tc_completed.png) | TC-07: kết thúc video |
| [report_assets/tc_fps1.png](report_assets/tc_fps1.png) | TC-12: FPS = 1 |
| [report_assets/fixed_sweep_00-14s.png](report_assets/fixed_sweep_00-14s.png) | **Sau sửa:** quét 1 ảnh/giây, 00:00–00:14 |
| [report_assets/fixed_sweep_15-27s.png](report_assets/fixed_sweep_15-27s.png) | **Sau sửa:** quét 1 ảnh/giây, 00:15–00:27 |
| [report_assets/fix_seek_paused.png](report_assets/fix_seek_paused.png) | **Sau sửa:** tua tới 00:16 khi pause, hình cập nhật đúng |
| [report_assets/fix_play_after_seek.png](report_assets/fix_play_after_seek.png) | **Sau sửa:** Play sau khi tua, phát tiếp từ vị trí mới |
| [report_assets/l04_fixed_22-25s.png](report_assets/l04_fixed_22-25s.png) | **Sau sửa L-04:** 00:22–00:25 của 3 lượt chạy (mỗi hàng 1 lượt), nhãn Camry hiện ở 00:24 |

Lệnh tái lập build đã dùng:

```bash
xcodebuild -project POC_CV.xcodeproj -scheme POC_CV -destination 'platform=iOS Simulator,name=iPhone 16 Pro' -configuration Debug build CODE_SIGNING_ALLOWED=NO
```
