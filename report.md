# Báo cáo: Nhận dạng biển số xe Việt Nam trên iOS (POC_CV)

| Mục | Giá trị |
|---|---|
| Ngày cập nhật | 28/11/2026 |
| Ứng dụng | `POC_CV`, nhánh `main` / `feature/optimizeWithGPU` @ `2e2aa59` |
| Dữ liệu và model | Project `/Users/OMRE-NGOCLV2/Projects/vn_car_detector` (dữ liệu Roboflow, checkpoint train trên Colab, script chuyển Core ML) |
| Môi trường nghiệm thu | Xcode 26.2 (17C52), iOS Simulator **iPhone 16 Pro – iOS 18.6**, Mac Apple M4 Pro / 24 GB, build Debug |
| Video kiểm thử | `POC_CV/Assets/test.MOV`: giao thông Hà Nội, 1920×1080, 29,97 fps, 27 giây (cùng file với `vn_car_detector/data/test.MOV`) |

Báo cáo đi theo đúng trình tự công việc:

1. **Vấn đề**
2. **Dữ liệu và model:** thu thập ảnh → gán nhãn trên Roboflow → fine-tune trên Google Colab → chuyển sang Core ML
3. **Nghiệm thu trên iOS Simulator**
4. **Kết quả:** độ chính xác, bỏ sót (không nhận được), nhận nhầm

## Tóm tắt

| Chỉ số (bản cuối, 3 lượt chạy toàn video) | Kết quả |
|---|---|
| Ô tô trong phạm vi được đọc đúng biển | **18/18 lượt-xe (100%)**. Lần nghiệm thu đầu: 10/12 (83%) |
| Bỏ sót trong phạm vi | **0** (trước khi sửa: xe Camry `30A-614.58` bị sót) |
| Hiển thị sai biển số | **0** trong 3 lượt. Rủi ro còn lại đo offline: 3/115 lần đọc được chấp nhận là sai (2,6%) |
| Hiển thị nhãn sai vị trí | Vẫn còn: nhãn bám sang xe bên cạnh khi xe rời khung; hộp "ma" khi đặt 1 FPS (mục 4.5) |
| Xe ngoài khả năng hiện tại | 4 ô tô có biển quá nhỏ (cao < ~30 px), bị che, hoặc vừa vào khung lúc hết video; xe máy đi ngược chiều không có biển trước |
| Lỗi đã sửa | 7 lỗi (L-01, L-02, L-03, L-04, L-11 và 2 vấn đề phát sinh khi sửa) |

**Kết luận: ĐẠT trên simulator với video kiểm thử.** Trước khi nghiệm thu chính thức cần: đo trên iPhone thật; xử lý nhãn sai vị trí (L-12, L-13); và xem lại dữ liệu train model định vị biển số (mục 2.2.3).

---

# 1. Vấn đề

## 1.1 Bài toán

App iOS cần đọc **biển số ô tô Việt Nam theo thời gian thực từ video**. App vẽ khung bám theo từng xe và hiển thị biển số đã đọc. Hiện tại app chạy trên video có sẵn; về sau sẽ dùng camera. Mọi thứ chạy trên máy bằng Core ML, không gọi server.

## 1.2 Kiến trúc hiện tại

```
Khung video ──► (1) Phát hiện xe ─────► (2) Định vị biển số ─────► (3) OCR ký tự ──► Chuỗi biển số
                yolo26n, 640×640        license_nano_model         latin_PP-OCRv5      (lọc regex VN
                COCO, lọc 4 lớp xe      320×320, crop từng xe      mobile_rec, CTC      + độ tin cậy)
                    │
                    └─► Tracking optical flow (Vision) 30 FPS: giữ ID xe giữa các lần detection
```

| Model | Nguồn trong `vn_car_detector` | Huấn luyện |
|---|---|---|
| `yolo26n.mlpackage` | `data/model_trained/coreml/640/yolo26n.mlpackage` (từ `data/model_trained/yolo26n.pt`) | Bản pretrained COCO 80 lớp của Ultralytics, **chưa fine-tune** |
| `license_nano_model.mlpackage` | `data/model_trained/coreml/320/license_nano_model.mlpackage` (từ `data/model_trained/vietnam_car_nano_model.pt`) | **Fine-tune trên Colab** từ `yolo26n.pt`, 1 lớp biển số (mục 2.3) |
| `latin_PP-OCRv5_mobile_rec.mlpackage` | `data/model_trained/coreml/320/latin_PP-OCRv5_mobile_rec.mlpackage` (từ `data/latin_PP-OCRv5_mobile_rec/`) | Bản pretrained của PaddleOCR, **chưa fine-tune** |

Ba file `.mlpackage` trong `POC_CV/Assets/coreml/` **trùng khớp từng byte** với bản export trong `vn_car_detector` (kiểm tra bằng SHA-1 của `weight.bin`: `ce399fe8…`, `e6b8aba2…`, `19e00d37…`).

## 1.3 Các vấn đề phát hiện trong quá trình làm

**Ở app** (tìm ra khi nghiệm thu trên simulator; đã sửa, chi tiết ở mục 4.8):

| Mã | Vấn đề | Ảnh hưởng |
|---|---|---|
| L-01 | Tracker của Vision bị rò rỉ: 46.624 lỗi `Exceeded maximum allowed number of Trackers` | Khung không bám theo xe, bị trễ hoặc lệch |
| L-02 | Hộp "ma" còn lại sau khi xe đi; nhãn trôi sang đối tượng khác; hai hộp cho một xe | Hiển thị sai vị trí |
| L-03 | Tua khi đang tạm dừng nhưng khung hình không đổi | Lỗi trải nghiệm |
| L-04 | Bỏ sót xe Camry `30A-614.58`: biển chỉ đọc được trong ~0,4 s, nhưng app OCR trên hộp tracker bị trễ và không thử lại | Bỏ sót biển |
| L-11 | Độ tin cậy OCR luôn ≈ 0,003 vì softmax bị áp hai lần | Không lọc được kết quả đọc kém |

**Ở dữ liệu và model** (tìm ra khi rà soát `vn_car_detector`; chưa xử lý):

| Vấn đề | Chi tiết |
|---|---|
| Bộ dữ liệu khai báo sai số lớp | 279/423 ảnh có nhãn lớp `1` (cả chiếc xe), nhưng `data.yaml` chỉ khai báo `0: bien_so`. Ultralytics bỏ qua ảnh có nhãn vượt số lớp, nên lần train v2 nhiều khả năng chỉ dùng 129/384 ảnh train và 9/29 ảnh valid |
| Tiền xử lý không khớp | Roboflow chuyển ảnh sang **ảnh xám + cân bằng tương phản**, nhưng app đưa vào model **ảnh màu, không cân bằng** |
| Model mới chưa được dùng | `bien_so_trained_v2.pt` (train 9/7, dữ liệu Roboflow v2) chưa được export và đưa vào app. App đang dùng bản train 13/5 |
| OCR chưa fine-tune | Dùng nguyên model latin của PaddleOCR. Phần lớn lỗi đọc sai đến từ các cặp ký tự dễ nhầm (6↔8, 9↔0) |

---

# 2. Dữ liệu và model

## 2.0 Quy trình tổng thể

```
(a) Thu thập ảnh          (b) Gán nhãn                 (c) Fine-tune             (d) Chuyển đổi             (e) Tích hợp
crawler/ + video   ──►    Roboflow: annotate,    ──►   Google Colab: tải     ──► Mac: export_*_to_     ──► Copy .mlpackage vào
thực tế                   chia tập, tiền xử lý,        dataset Roboflow,          coreml.py → .mlpackage     POC_CV/Assets/coreml,
                          augmentation, export         train Ultralytics          (FP16, iOS 15)              build, nghiệm thu (mục 3)
                          YOLO                         → best.pt
```

## 2.1 Thu thập dữ liệu hình ảnh

### 2.1.1 Hiện trạng

- **Ảnh crawl từ internet** bằng [`vn_car_detector/crawler/bienso_crawler.py`](../vn_car_detector/crawler/bienso_crawler.py):
  - Dùng DuckDuckGo Images (`ddgs`), tải 100 ảnh cho từ khoá "biển số xe ô tô việt nam" vào `data/dataset/car_plates2`, và 100 ảnh cho "biển số xe máy việt nam" vào `data/dataset/motorbike_plates2`.
  - Script còn một hàm cũ dùng Google Images (`icrawler`).
- Bộ dữ liệu hiện tại có **163 ảnh gốc**: 162 ảnh crawler (tên `img_N`) và 1 ảnh khác (`bien-so2023…`).
- Đặc điểm: phần lớn là **ảnh chụp cận một chiếc xe**. Hộp xe có trung vị 372×312 px trên ảnh 640×640; biển số trung vị 142×68 px. Gần giống ảnh crop xe mà app đưa vào model định vị biển số.
- **Video:** `data/test.MOV` dùng để kiểm thử, không đưa vào tập train.

### 2.1.2 Hướng dẫn thu thập bổ sung

1. **Quay video tại hiện trường triển khai thật:** cùng loại camera, cùng độ cao và góc đặt. Phủ đủ các điều kiện: sáng/trưa/tối, mưa, ngược sáng; biển 1 dòng và 2 dòng; biển trắng/vàng/xanh/đỏ.
2. **Trích khung hình** 2–3 khung/giây:
   ```bash
   ffmpeg -i video.mp4 -vf fps=3 -q:v 2 frames/video_%06d.jpg
   ```
3. **Ưu tiên các trường hợp app đang yếu:**
   - biển nhỏ (xe ở xa, biển cao 20–40 px);
   - xe bị che một phần;
   - xe cắt ngang gần camera (như xe Camry);
   - xe máy chụp từ phía sau.
4. **Chia tập theo video hoặc theo ngày,** không chia theo khung hình, để tránh cùng một xe nằm ở cả tập train và tập test.
5. **Pháp lý:**
   - Ảnh crawl từ web có thể có bản quyền; cần kiểm tra trước khi dùng cho sản phẩm.
   - Biển số và khuôn mặt là dữ liệu cá nhân: lưu trữ có phân quyền, tuân thủ Nghị định 13/2023/NĐ-CP và Luật Bảo vệ dữ liệu cá nhân.

## 2.2 Gán nhãn trên Roboflow

### 2.2.1 Project hiện tại

| Thuộc tính | Giá trị |
|---|---|
| Workspace / Project / Version | `ngoclv0390s-workspace` / `vietnamcarlicensetest` / **v2** |
| URL | https://universe.roboflow.com/ngoclv0390s-workspace/vietnamcarlicensetest/dataset/2 |
| Giấy phép | CC BY 4.0 |
| Bản export | 9/7/2026, định dạng YOLO (YOLO26), lưu tại `vn_car_detector/data/VietNamCarLicense/` (và `VietNamCarLicense.zip`) |
| Tiền xử lý | Tự xoay theo EXIF; resize 640×640 (Fit, viền trắng); **ảnh xám**; **cân bằng tương phản thích nghi** |
| Augmentation (×3, chỉ tập train) | Xoay ngẫu nhiên −15° → +15°; shear ±10° ngang và dọc |

| Tập | Ảnh (sau augment) | Ảnh gốc | Nhãn |
|---|---|---|---|
| train | 384 | 124 | 975 |
| valid | 29 | 29 | 73 |
| test | 10 | 10 | 15 |

| Lớp trong file nhãn | Số nhãn | Dạng | Kích thước trung vị | Ý nghĩa |
|---|---|---|---|---|
| `0` | 630 | 537 polygon + 93 bbox | 142×68 px | Biển số |
| `1` | 433 (trong 279 ảnh) | bbox | 372×312 px | **Cả chiếc xe**, nhưng **không được khai báo** trong `data.yaml` |

### 2.2.2 Các bước gán nhãn trên Roboflow

1. **Tạo project:** *Create New Project* → loại **Object Detection** → đặt tên lớp. Khuyến nghị chỉ dùng **1 lớp `bien_so`** cho model định vị biển số.
2. **Tải ảnh lên:** kéo-thả trong *Upload*, hoặc dùng Python:
   ```python
   import roboflow
   rf = roboflow.Roboflow(api_key=API_KEY)  # lấy từ Settings → Roboflow API; KHÔNG commit key vào git
   rf.workspace("ngoclv0390s-workspace").project("vietnamcarlicensetest").upload("frames/xxx.jpg")
   ```
3. **Annotate:** mở *Annotate* → chọn từng batch ảnh → vẽ bằng **Bounding Box Tool** → chọn lớp → lưu.
   - Có thể dùng **Smart Polygon** hoặc **Label Assist** (dùng model đã train để gợi ý nhãn) để gán nhanh, rồi chỉnh tay.
   - Nhãn polygon vẫn dùng được: Ultralytics tự đổi polygon thành hộp khi train bài toán detect.
4. **Quy tắc gán nhãn biển số:**
   - Hộp ôm sát viền ngoài tấm biển, gồm cả viền kim loại; không lấy khung biển trang trí.
   - Biển 2 dòng (xe máy, biển vuông): **một hộp bao cả 2 dòng**.
   - Biển nghiêng: vẽ hộp thẳng bao trọn 4 góc.
   - Biển mờ hoặc bị che một phần: **vẫn gán** (detector cần học các trường hợp này).
   - Gán tất cả màu biển; ảnh không có biển để trống nhãn (mẫu âm).
   - **Không gán thêm lớp khác (ví dụ "xe") vào project này.** Nếu cần nhãn xe thì tạo project riêng, hoặc phải khai báo đủ lớp khi train.
5. **Review:** dùng *Annotate → Review* để người thứ hai duyệt. Duyệt 100% tập valid/test và ≥ 10% tập train.
6. **Tạo version** (*Generate → New Version*):
   - **Train/Valid/Test Split:** khuyến nghị 70/20/10. Tập valid/test hiện tại chỉ có 29/10 ảnh, quá ít để đánh giá tin cậy.
   - **Preprocessing:** giữ *Auto-Orient* và *Resize 640×640*. **Tắt *Grayscale* và *Auto-Adjust Contrast*** vì app đưa ảnh màu chưa cân bằng vào model (hoặc phải thêm đúng bước đó vào app).
   - **Modify Classes:** nếu project còn lớp xe thì **Omit** lớp đó, để file nhãn chỉ có lớp `0`.
   - **Augmentation:** xoay ±15°, shear ±10°, độ sáng ±25%, blur nhẹ, noise; ×3 trên tập train.
7. **Export:** *Export Dataset* → định dạng **YOLOv8 / YOLO26** (cùng định dạng file `.txt`: `class cx cy w h`) → *Show download code* để lấy đoạn code tải về trên Colab (mục 2.3).

### 2.2.3 Kiểm tra sau khi export (bắt buộc)

Chạy đoạn kiểm tra này trước khi train. Lỗi lớp `1` ở bản v2 hiện tại sẽ bị phát hiện ngay ở bước này.

```python
import glob, collections, yaml
names = yaml.safe_load(open("VietNamCarLicense/data.yaml"))["names"]
cls = collections.Counter(l.split()[0] for f in glob.glob("VietNamCarLicense/*/labels/*.txt") for l in open(f) if l.strip())
print("khai báo:", names, "| trong nhãn:", dict(cls))
assert all(int(c) < len(names) for c in cls), "Có nhãn thuộc lớp không khai báo: Ultralytics sẽ BỎ ảnh đó"
```

Khi train, xem trong log của Ultralytics có dòng `ignoring corrupt image/label` hay không. Nếu có thì dữ liệu chưa sạch.

**Nhãn cho OCR:** Roboflow không có công cụ chép nội dung chữ trên biển. Nếu fine-tune OCR thì cắt ảnh biển từ bản export, rồi gán nội dung bằng PPOCRLabel hoặc Label Studio. Định dạng `đường_dẫn_ảnh<TAB>30A-612.35`: chép đúng ký tự in trên biển, viết hoa; biển 2 dòng tách thành 2 ảnh, mỗi dòng một ảnh.

## 2.3 Fine-tune trên Google Colab

### 2.3.1 Các lần train đã có (đọc từ checkpoint trong `vn_car_detector`)

| Checkpoint | Ngày train | Dữ liệu trên Colab | Tham số | Kết quả trên tập valid |
|---|---|---|---|---|
| `data/model_trained/vietnam_car_nano_model.pt` (**đang dùng trong app**) | 13/5/2026, ultralytics 8.4.49 | `/content/dataset2/data.yaml`, lớp `VietNamCarLicenseTest` | `yolo26n.pt`, 50 epoch, imgsz 640, batch 16, lr0 0,01 | P 0,924 · R 0,925 · mAP50 **0,960** · mAP50-95 0,785 |
| `data/bien_so_trained_v2.pt` (chưa dùng) | 9/7/2026, ultralytics 8.4.90 | `/content/dataset2/VietNamCarLicense/data.yaml` (Roboflow v2), lớp `bien_so` | `yolo26n.pt`, 100 epoch, imgsz 640, batch 16, lr0 0,001, patience 20 | P 0,993 · R 0,900 · mAP50 **0,978** · mAP50-95 0,849 ⚠️ |
| `data/model_trained/yolo26n.pt` (phát hiện xe) | Pretrained của Ultralytics | COCO | — | mAP50 0,557 trên COCO (80 lớp) |

⚠️ Kết quả của bản v2 có thể chỉ được tính trên **9 ảnh valid** (do lỗi lớp `1` ở mục 2.2.3), nên chưa đủ tin cậy để so sánh.

### 2.3.2 Notebook Colab

1. **Runtime → Change runtime type → GPU** (T4 với bản miễn phí).
2. Cài thư viện và tải dataset từ Roboflow. API key lưu trong *Colab Secrets*, không ghi thẳng vào notebook:
   ```python
   !pip -q install "ultralytics==8.4.90" roboflow
   from google.colab import userdata, drive
   drive.mount('/content/drive')
   from roboflow import Roboflow
   rf = Roboflow(api_key=userdata.get('ROBOFLOW_API_KEY'))
   ds = rf.workspace("ngoclv0390s-workspace").project("vietnamcarlicensetest").version(3).download("yolov8", location="/content/dataset")
   # version(3) = bản mới tạo sau khi sửa lớp và tiền xử lý ở mục 2.2.2
   ```
3. **Kiểm tra nhãn** bằng đoạn code ở mục 2.2.3. Sửa `data.yaml` nếu cần (`names: {0: bien_so}`, đường dẫn train/val/test).
4. **Train** (lưu kết quả thẳng lên Drive để không mất khi phiên Colab bị ngắt):
   ```python
   from ultralytics import YOLO
   model = YOLO("yolo26n.pt")
   model.train(data="/content/dataset/data.yaml",
               imgsz=320,          # = kích thước app dùng (320). Bản cũ train 640 nhưng export 320 nên bị lệch
               epochs=100, patience=20, batch=16, lr0=0.001,
               fliplr=0.5, mosaic=1.0, hsv_v=0.4, degrees=5,
               project="/content/drive/MyDrive/vn_car_detector/runs", name="bien_so_v3")
   ```
   Bị ngắt giữa chừng thì tiếp tục bằng: `YOLO(".../bien_so_v3/weights/last.pt").train(resume=True)`.
5. **Đánh giá** trên tập test:
   ```python
   m = YOLO(".../bien_so_v3/weights/best.pt").val(data="/content/dataset/data.yaml", split="test", imgsz=320)
   print(m.box.map50, m.box.map, m.box.mp, m.box.mr)
   ```
   Xem thêm `results.png`, `confusion_matrix.png`, `val_batch*_pred.jpg`. Đề xuất ngưỡng đạt: mAP50 ≥ 0,95 và recall ≥ 0,95 trên tập test độc lập.
6. **Tải `best.pt` về** `vn_car_detector/data/model_trained/` (ví dụ `bien_so_v3.pt`). Bước chuyển Core ML (mục 2.4) chạy trên Mac.

**Model phát hiện xe** có thể fine-tune theo đúng quy trình trên, với 4 lớp `car`/`motorcycle`/`bus`/`truck` và `imgsz=640`. Nếu đổi lớp thì phải sửa `VehicleDetector.Constants.allowedClassIndices` trong app (hiện là `[2, 3, 5, 7]` theo COCO).

**OCR** (tuỳ chọn) fine-tune bằng PaddleOCR trên Colab:
- dùng config `latin_PP-OCRv5_mobile_rec` cùng pretrained weights;
- **giữ nguyên `ppocrv5_latin_dict.txt`** để output vẫn là `[1,40,838]`;
- learning rate khoảng 1e-4;
- sau khi train thì export inference model, rồi chuyển Core ML như mục 2.4.2.

## 2.4 Chuyển đổi sang Core ML (chạy trên Mac, trong `vn_car_detector`)

```bash
cd /Users/OMRE-NGOCLV2/Projects/vn_car_detector
.venv/bin/python -m pip install -r requirements.txt   # Python 3.11, torch 2.7.0, coremltools >= 9.0
```

### 2.4.1 YOLO → Core ML: [`yolo/export_yolo_to_coreml.py`](../vn_car_detector/yolo/export_yolo_to_coreml.py)

```bash
# Model định vị biển số, input 320
.venv/bin/python yolo/export_yolo_to_coreml.py --model data/model_trained/bien_so_v3.pt \
    --output-dir data/model_trained/coreml/320 --imgsz 320 --quantize fp16 --no-nms
# Model phát hiện xe, input 640
.venv/bin/python yolo/export_yolo_to_coreml.py --model data/model_trained/yolo26n.pt \
    --output-dir data/model_trained/coreml/640 --imgsz 640 --quantize fp16 --no-nms
```

- YOLO26 là model end-to-end (không cần NMS), nên dù truyền `--nms`, Ultralytics vẫn tự chuyển về `nms=False`. Output là `[1,300,6]` = `[x1,y1,x2,y2,score,class]`.
- Script đặt tên file theo checkpoint, nên **phải đổi tên** thành `license_nano_model.mlpackage` / `yolo26n.mlpackage` vì app nạp model theo tên.

### 2.4.2 PaddleOCR → Core ML: [`yolo/export_paddle_ocr_to_coreml.py`](../vn_car_detector/yolo/export_paddle_ocr_to_coreml.py)

```
inference.json + inference.pdiparams ─paddle2onnx─► ONNX động ─onnxsim (x:1,3,48,320)─► ocr_model_static.onnx
      ─onnx2torch + torch.jit.trace─► TorchScript ─coremltools (mlprogram, FP16, iOS15)─► latin_PP-OCRv5_mobile_rec.mlpackage
```

```bash
.venv/bin/python yolo/export_paddle_ocr_to_coreml.py                 # dùng ONNX static có sẵn
.venv/bin/python yolo/export_paddle_ocr_to_coreml.py --rebuild-onnx  # tạo lại từ Paddle (cần paddle2onnx; trên Mac arm64 nên làm bước này trên Colab)
```

**Lưu ý:** README của `vn_car_detector` ghi output OCR là logits. Thực tế đã kiểm chứng: **output đã qua softmax** (tổng mỗi bước thời gian = 1). Đây là nguyên nhân L-11. App hiện tự nhận biết được cả hai dạng.

### 2.4.3 Kiểm tra và tích hợp vào app

| Model | Input | Output | Ghi chú cho app |
|---|---|---|---|
| `yolo26n` | `image` RGB 640×640 | `[1,300,6]` | Lọc lớp COCO `[2,3,5,7]`, ngưỡng 0,35 |
| `license_nano_model` | `image` RGB 320×320 | `[1,300,6]` | Input là crop xe nới 4% mỗi cạnh, ngưỡng 0,30 |
| `latin_PP-OCRv5_mobile_rec` | `x` `[1,3,48,320]`, chuẩn hoá `(p/255−0,5)/0,5` | `[1,40,838]` xác suất | Cần `ppocrv5_latin_dict.txt` (836 ký tự + blank + space) |

1. Mở từng `.mlpackage` trong Xcode: tab *General* để kiểm tra input/output, tab *Preview* thử bằng ảnh, tab *Performance* đo trên iPhone thật.
2. Copy vào `POC_CV/Assets/coreml/` và **giữ đúng tên file**. Thư mục này là file-system synchronized group nên không cần sửa `.pbxproj`.
3. Build và chạy lại toàn bộ nghiệm thu ở mục 3. So sánh bảng 4.2 trước và sau khi thay model.

---

# 3. Chạy nghiệm thu trên iOS Simulator

## 3.1 Build và cài đặt

```bash
xcodebuild -project POC_CV.xcodeproj -scheme POC_CV -destination 'platform=iOS Simulator,name=iPhone 16 Pro' -configuration Debug -derivedDataPath build/DD build CODE_SIGNING_ALLOWED=NO
```

```bash
xcrun simctl install booted build/DD/Build/Products/Debug-iphonesimulator/POC_CV.app && xcrun simctl launch booted com.one.oned.tcbsaleapp.qc
```

Kết quả build: thành công, 0 lỗi. Còn 1 warning về Swift 6 có từ trước (`HomeViewModel.swift`, `AnyHashable`/`Sendable`). Dự án **không có test target** (unit/UI test), nên toàn bộ nghiệm thu là thủ công kết hợp đo tự động.

## 3.2 Phương pháp đo

| Hạng mục | Cách đo |
|---|---|
| Chức năng giao diện | Thao tác trên simulator (Pause, Play, Replay, tua, thanh FPS) và chụp màn hình |
| Độ chính xác end-to-end | Phát toàn video, chụp **1 ảnh/giây**, đồng thời ghi log debug của pipeline: `xcrun simctl spawn booted log stream --level debug --predicate 'subsystem == "com.poccv.tracking"'`. Log ghi lại từng lần tạo/xoá track, gửi OCR, kết quả OCR (chuỗi, độ tin cậy, chấp nhận/loại) |
| Độ chính xác từng tầng model | **Harness offline:** biên dịch nguyên code `Service/Tracking/*.swift` của app thành công cụ macOS; chạy 3 model trên 1/3 số khung (279 khung) của `test.MOV` bằng hộp detection; ghi kết quả từng tầng |
| Ground truth | 6 ô tô có biển trước nhìn rõ và đủ lớn (mục 4.2). Xe máy trong video đi ngược về phía camera nên không thấy biển (biển xe máy ở phía sau) |
| Hiệu năng | `ps` (RSS, %CPU) mỗi 2 giây và `footprint` (phys_footprint) |

## 3.3 Kịch bản kiểm thử giao diện (bản cuối `2e2aa59`)

| ID | Kịch bản | Kết quả mong đợi | Kết quả | |
|---|---|---|---|---|
| TC-01 | Build Debug cho simulator | Thành công | 0 lỗi | ✅ |
| TC-02 | Mở app | Tự phát video có sẵn | "Playing. Detecting up to 30 FPS." | ✅ |
| TC-03 | Hiển thị | Đúng hướng, aspect-fit | Đúng | ✅ |
| TC-04 | Pause | Dừng hình, nút đổi thành Play | "Paused at 00:04." ([ảnh](report_assets/final_tc_paused.png)) | ✅ |
| TC-05 | Tua khi đang Pause | Khung hình nhảy đến vị trí mới | "Seeked to 00:21.", hình cập nhật ([ảnh](report_assets/final_tc_seek_paused.png)) | ✅ (trước khi sửa: ❌ L-03) |
| TC-06 | Play sau khi tua | Phát tiếp từ vị trí mới | Đúng | ✅ |
| TC-07 | Thanh FPS 30 → 1 → 30 | Nhãn và trạng thái cập nhật | Đúng. Ở 1 FPS xuất hiện **hộp ma** ([ảnh](report_assets/final_tc_fps1_ghost.png), L-13) | ⚠️ |
| TC-08 | Replay | Phát lại từ đầu | Đúng | ✅ |
| TC-09 | Hết video | "Playback completed…", nút Play | Đúng ([ảnh](report_assets/final_tc_completed.png)) | ✅ |
| TC-10 | Khung bám theo xe | Khớp thân xe, mất khi xe rời khung | Đạt; còn nhãn sai vị trí khi xe rời khung (mục 4.5) | ⚠️ (trước khi sửa: ❌ L-01, L-02) |
| TC-11 | Log lỗi | Không có lỗi lặp | 0 lỗi tracker (trước khi sửa: 46.624) | ✅ |
| TC-12 | Ổn định | Không crash | Không crash qua nhiều lần khởi động trong khoảng 1 giờ | ✅ |

## 3.4 Các vòng nghiệm thu và sửa lỗi

| Vòng | Commit | Nội dung | Kết quả chính |
|---|---|---|---|
| 1 | `d1c42f5` (gốc) | Nghiệm thu lần đầu | 5/6 xe; 46.624 lỗi tracker; hộp ma, nhãn trôi; tua khi pause hỏng |
| 2 | `caf87d9` | Sửa L-01, L-02, L-03 | 0 lỗi tracker, khung khớp xe; Camry vẫn sót |
| 3 | `3b72574` | Sửa L-04, L-11. Thử 4 phương án, phương án cuối: OCR trên khung và hộp của detection | **6/6 xe ở cả 3 lượt**, 0 đọc sai |

---

# 4. Kết quả

## 4.1 Tổng hợp độ chính xác

| Chỉ số | Lần đầu (vòng 1) | Bản cuối (vòng 3) |
|---|---|---|
| Số lượt-xe trong phạm vi | 12 (6 xe × 2 lượt) | 18 (6 xe × 3 lượt) |
| **Đọc đúng (recall)** | 10/12 = **83%** | 18/18 = **100%** |
| **Không nhận được (bỏ sót)** | 2 (Camry ×2) | **0** |
| **Nhận nhầm biển số** (hiển thị chuỗi sai) | 0 | **0** |
| **Precision** | 10/10 = 100% | 18/18 = 100% |
| Nhãn hiển thị sai vị trí | Nhiều: hộp ma ở 4/5 xe, nhãn trôi sang xe máy, 2 hộp cho 1 xe | Còn một số trường hợp khi xe rời khung và khi đặt 1 FPS (mục 4.5) |

## 4.2 Kết quả theo từng xe

Thời điểm `t` là thời điểm của khung hình được OCR. Nhãn hiện trên màn hình muộn hơn khoảng 0,2–0,35 s trên simulator.

| # | Xe | Biển | Khoảng đọc được (offline) | Lần đọc đúng đầu tiên trong app: lượt 12 / 13 / 14 | Vòng 1 |
|---|---|---|---|---|---|
| 1 | Taxi Kia trắng | 29A-331.85 | 0,00 – 1,20 s | 0,00 / 0,00 / 0,00 | ✅ |
| 2 | SUV Honda xám | 30A-612.35 | 2,30 – 4,30 s | 2,19 / 2,32 / 2,28 | ✅ |
| 3 | MPV Toyota bạc | 29A-901.01 | 8,61 – 11,11 s | 9,03 / 9,28 / 9,25 | ✅ |
| 4 | Sedan Toyota vàng cát | 30A-613.29 | 17,61 – 20,42 s | 18,92 / 18,42 / 18,11 | ✅ |
| 5 | SUV Hyundai bạc | 30V-4495 | 20,72 – 22,82 s | 21,26 / 20,98 / 21,25 | ✅ |
| 6 | Sedan Toyota đen | 30A-614.58 | **23,62 – 23,92 s (chỉ 0,3 s)** | 23,69 / 23,68 / 23,71 | ❌ bỏ sót |

Ảnh minh chứng:
- Sau khi sửa: [fixed_sweep_00-14s.png](report_assets/fixed_sweep_00-14s.png), [fixed_sweep_15-27s.png](report_assets/fixed_sweep_15-27s.png). Nhãn Camry ở 3 lượt: [l04_fixed_22-25s.png](report_assets/l04_fixed_22-25s.png)
- Trước khi sửa: [sweep_00-17s.png](report_assets/sweep_00-17s.png), [sweep_18-27s.png](report_assets/sweep_18-27s.png)

## 4.3 Độ chính xác từng lần đọc (offline, theo khung hình)

Đo trên 279 khung (1/3 số khung của video), dùng hộp detection:

| Tầng | Số lượng |
|---|---|
| Hộp xe đủ lớn để OCR (cao ≥ 108 px) / dưới ngưỡng | 609 / 121 |
| Không định vị được biển (không có biển, bị che, quá nhỏ) | 323 |
| Định vị được biển và chạy OCR | 286 |
| → đọc đúng | 113 |
| → đọc ra chuỗi sai nhưng **vẫn khớp định dạng biển VN** | 8 |
| → chuỗi không hợp lệ (bị regex loại) | 165 |

| Bộ lọc kết quả | Đúng | Sai | **Precision** | Lần đọc đúng bị loại oan |
|---|---|---|---|---|
| Chỉ regex (trước khi sửa L-11) | 113 | 8 | **93,4%** | — |
| Regex + độ tin cậy ≥ 0,85 + loại biển chạm mép crop (bản cuối) | 112 | 3 | **97,4%** | 1 (`30V 4495`, 0,83) |

Phân bố độ tin cậy: lần đọc đúng 0,83–1,00 (trung vị 0,965); lần đọc sai mà khớp regex 0,66–0,96 (trung vị 0,84).

## 4.4 Không nhận được (bỏ sót)

**Trong phạm vi: 0 ở bản cuối.** Trường hợp bỏ sót trước đây (Camry, L-04) có 3 nguyên nhân:
1. Xe bị bó đồ chơi của người bán hàng rong che đến 23,5 s, rồi rời mép trái khung ở 24,0 s. Khoảng đọc được chỉ 0,3–0,4 s.
2. App cắt ảnh để OCR bằng hộp tracker, hộp này trễ sau xe (xe đi ngang khoảng 1.400 px/s) nên cắt mất biển.
3. Lần OCR thất bại khi xe còn bị che không bao giờ được thử lại.

Minh chứng: [l04_occluded_23.49s.png](report_assets/l04_occluded_23.49s.png), [l04_plate_23.69s.png](report_assets/l04_plate_23.69s.png), [l04_plate_cut_23.99s.png](report_assets/l04_plate_cut_23.99s.png).

**Ngoài khả năng hiện tại** (không tính vào recall, nhưng là bỏ sót thực tế):

| Xe | Thời điểm | Lý do |
|---|---|---|
| MPV bạc chạy sau taxi Kia | 0,0 – 0,6 s | Biển bị xe Kia che; model định vị biển không thấy biển |
| Suzuki trắng | 18,5 – 21,1 s | Biển chỉ cao khoảng 15–20 px; model định vị biển không thấy ở mọi khung |
| Chevrolet Spark xanh | 25,0 – 27,8 s | Biển cao 14–20 px; OCR chỉ ra ký tự rác; video kết thúc |
| Ô tô đen vào khung ở mép phải | 27,0 – 27,8 s | Vừa vào khung lúc hết video; biển bị cắt ở mép |
| Xe máy (phần lớn phương tiện trong video) | Cả video | Đi ngược về phía camera; xe máy Việt Nam chỉ có biển sau |

**Ngưỡng kích thước:** OCR chỉ đọc đúng khi **biển cao khoảng 30 px trở lên**. Ví dụ xe Honda: biển cao 19–30 px thì OCR ra chuỗi rác hoặc gần đúng (`304 61235`); từ 31 px thì đọc đúng `30A 61235`. Muốn đọc xe ở xa hơn thì cần camera độ phân giải cao hơn, crop biển với độ phân giải cao hơn, hoặc fine-tune OCR với ảnh biển nhỏ.

## 4.5 Nhận nhầm

### 4.5.1 Sai nội dung biển số

- **Bản cuối: 0 lần hiển thị biển sai** trong 3 lượt. Có 2 lần đọc bị loại vì độ tin cậy thấp: `30L-61329` (0,77) và `30V 4495` (0,84).
- **Rủi ro còn lại**, đo offline: 3/115 lần đọc được chấp nhận vẫn sai (2,6%):

| Đọc thành | Biển đúng | Độ tin cậy | Loại lỗi |
|---|---|---|---|
| `30A-81235` | 30A-612.35 | 0,90 | 6 → 8 |
| `30V-4405` | 30V-4495 | 0,96 | 9 → 0 |

- Ở các phiên bản trung gian khi đang sửa L-04, hai lỗi này **đã thực sự hiển thị** trong khoảng 1 giây, trước khi được thay bằng lần đọc đúng rõ hơn. Cũng ở phiên bản trung gian, biển bị cắt `30A-614.5` được chấp nhận với độ tin cậy 0,99. Lỗi này đã được chặn bằng quy tắc loại biển chạm mép crop.
- **Hướng giảm:** bỏ phiếu qua nhiều lần đọc (chỉ hiển thị khi ≥ 2 lần đọc trùng nhau), và fine-tune OCR với biển Việt Nam (mục 2.3).

### 4.5.2 Sai vị trí (nhãn nằm trên đối tượng khác)

| Mã | Hiện tượng | Bản cuối | Minh chứng |
|---|---|---|---|
| (L-02, đã sửa) | Hộp ma sau khi xe đi; nhãn taxi trôi sang xe máy; 2 hộp cho 1 xe | Không còn quan sát thấy ở 30 FPS | [sweep_00-17s.png](report_assets/sweep_00-17s.png) (trước khi sửa) |
| L-12 | Hộp bám vào vật che xe: nhãn `30V-4495` nằm trên bó đồ chơi | Còn | [l04_sweep_20-27s.png](report_assets/l04_sweep_20-27s.png), ô 00:23 |
| L-12 | Khi taxi Kia ra mép trái, hộp `29A-331.85` đè lên xe MPV bạc phía sau | Còn (00:02) | [final_tc_playing.png](report_assets/final_tc_playing.png) |
| **L-13 (mới)** | Ở **1 FPS**, hộp `30V-4495` còn lại trên mặt đường trống vài giây sau khi xe đi | Còn | [final_tc_fps1_ghost.png](report_assets/final_tc_fps1_ghost.png) |

Nguyên nhân L-13: ở 1 FPS, cả tracking lẫn detector chỉ chạy 1 lần mỗi giây, nên optical flow không bám được. Track chỉ bị xoá sau 5 lần detector không thấy (tức khoảng 5 giây).

Hướng sửa:
- **L-12:** chỉ hiển thị nhãn khi track vừa được detector xác nhận (`missedDetections ≤ 1`).
- **L-13:** tính thời hạn của track theo thời gian thay vì theo số lần detection, và đặt FPS tối thiểu khoảng 10.

## 4.6 Hiệu năng (simulator, không đại diện cho máy thật)

| Chỉ số | Vòng 1 (lần đầu) | Vòng 2 (sau sửa L-01) | Vòng 3 (bản cuối) |
|---|---|---|---|
| CPU khi phát | 100–134% | 376–538% | trung vị 445–467% |
| RSS | 409–431 MB | 517–654 MB | (chưa đo riêng) |
| phys_footprint (đỉnh) | 933 MB (972 MB) | 284 MB (392 MB) | (chưa đo riêng) |
| Số lần gửi OCR / job bị đẩy khỏi hàng đợi trong một lượt | (chưa có log) | 87 / 3 | 127–132 / 6–9 |

CPU tăng vì tracking optical flow **giờ mới thực sự chạy**. Ở lần đầu, tracking hỏng ngay sau khoảng 3 giây nên gần như không tốn CPU. Simulator chạy Core ML không có Neural Engine, nên cần đo lại trên iPhone thật bằng Instruments (Time Profiler, Energy, Allocations) và Core ML Performance Report.

## 4.7 Danh sách lỗi và trạng thái

| Mã | Mức | Mô tả | Trạng thái |
|---|---|---|---|
| L-01 | Cao | Rò rỉ tracker của Vision | ✅ Đã sửa (`caf87d9`) |
| L-02 | Cao | Hộp ma, nhãn trôi, hộp trùng; nhận cả người và đồ vật là xe | ✅ Đã sửa (`caf87d9`) |
| L-03 | Trung bình | Tua khi pause không cập nhật khung hình | ✅ Đã sửa (`caf87d9`) |
| L-04 | Trung bình | Bỏ sót xe Camry | ✅ Đã sửa (`3b72574`) |
| L-11 | Trung bình | Độ tin cậy OCR bị tính sai | ✅ Đã sửa (`3b72574`) |
| — | — | Phát sinh khi sửa L-04: thử lại OCR làm tràn hàng đợi; chấp nhận biển bị cắt | ✅ Đã sửa (`3b72574`) |
| L-12 | Thấp–TB | Nhãn bám vào vật che hoặc xe bên cạnh khi xe rời khung | ⏳ Chưa sửa |
| L-13 | Thấp | Hộp ma ở FPS thấp (1 FPS) | ⏳ Chưa sửa |
| L-05/L-10 | Cần đo | Bộ nhớ và CPU trên thiết bị thật | ⏳ Chưa đo |
| D-01 | Cao (dữ liệu) | Bộ dữ liệu Roboflow v2 có lớp `1` không khai báo, ảnh bị bỏ khi train | ⏳ Chưa xử lý (mục 2.2) |
| D-02 | Trung bình (dữ liệu) | Train bằng ảnh xám đã cân bằng, chạy bằng ảnh màu | ⏳ Chưa xử lý |
| D-03 | Trung bình | Model train ở 640 nhưng export ở 320 | ⏳ Train lại ở 320 hoặc export 640 |
| Khác | Thấp | Warning Swift 6 ở `HomeViewModel.swift`; README module Tracking bị đóng gói vào app; chưa có test target; Bundle ID trùng app khác | ⏳ |
| Pháp lý | — | Model YOLO của Ultralytics theo giấy phép AGPL-3.0, cần license nếu phát hành thương mại; ảnh crawl từ web có bản quyền | ⏳ Cần xác nhận |

## 4.8 Kết luận và bước tiếp theo

**Kết luận:** Pipeline đọc đúng **100% (18/18)** ô tô trong phạm vi ở 3 lượt chạy video kiểm thử. Không có lần nào hiển thị sai biển số. Đã sửa 5 lỗi chính (L-01 → L-04, L-11) và 2 vấn đề phát sinh khi sửa. Giới hạn: chỉ kiểm thử trên **simulator, với một video 27 giây và 6 xe mục tiêu**, nên kết quả chưa đủ đại diện về mặt thống kê.

Bước tiếp theo, theo thứ tự ưu tiên:

1. **Dữ liệu:**
   - Sửa D-01 và D-02 trên Roboflow: bỏ lớp xe, tắt ảnh xám và cân bằng tương phản, mở rộng tập valid/test.
   - Train lại ở imgsz 320 trên Colab, export Core ML, nghiệm thu lại và so với bảng 4.2.
2. **Bộ kiểm thử lớn hơn:** ≥ 10 video thực tế (ngày/đêm, mưa, xe máy từ phía sau, biển 2 dòng) có ground truth, để tính recall/precision có ý nghĩa thống kê.
3. **Giảm nhận nhầm:** bỏ phiếu qua nhiều lần đọc; sửa L-12, L-13; fine-tune OCR cho biển Việt Nam; tách biển 2 dòng trước khi OCR.
4. **Thiết bị thật:** đo FPS, độ trễ, CPU, bộ nhớ, nhiệt độ.

---

## Phụ lục A. Ảnh minh chứng (`report_assets/`)

| File | Nội dung |
|---|---|
| `final_tc_playing.png`, `final_tc_paused.png`, `final_tc_seek_paused.png`, `final_tc_fps1_ghost.png`, `final_tc_replay.png`, `final_tc_completed.png` | Kiểm thử giao diện trên bản cuối |
| `fixed_sweep_00-14s.png`, `fixed_sweep_15-27s.png` | Quét 1 ảnh/giây sau khi sửa L-01, L-02 |
| `l04_fixed_22-25s.png` | 00:22–00:25 của 3 lượt bản cuối (mỗi hàng 1 lượt) |
| `l04_occluded_23.49s.png`, `l04_plate_23.69s.png`, `l04_plate_cut_23.99s.png`, `l04_sweep_20-27s.png` | Điều tra L-04 |
| `sweep_00-17s.png`, `sweep_18-27s.png`, `run1_*.png`, `tc_*.png` | Lần nghiệm thu đầu (trước khi sửa) |
| `fix_seek_paused.png`, `fix_play_after_seek.png` | Kiểm tra lại L-03 |

## Phụ lục B. Thông số pipeline trong app

| Thông số | Giá trị | Vị trí trong code |
|---|---|---|
| Lớp xe được nhận | COCO `[2,3,5,7]` | `VehicleDetector.Constants.allowedClassIndices` |
| Ngưỡng phát hiện xe / biển số | 0,35 / 0,30 | `VehicleDetector`, `LicensePlateLocator` |
| Chiều cao xe tối thiểu để OCR | max(64 px, 10% chiều cao khung) | `TrackingEngine.Constants` |
| Nới crop xe / crop biển | 4% / 8% | `HierarchicalDetectionPipeline.Constants` |
| Ngưỡng độ tin cậy OCR | 0,85 | `TrackingEngine.Constants.minPlateConfidence` |
| Thử lại OCR | Sau 0,25 s, tối đa 4 lần nếu xe không lớn thêm | `TrackingEngine.Constants` |
| Định dạng biển hợp lệ | `^[0-9]{2}([A-Z]{1,2}\|[A-Z][0-9])[0-9]{4,5}$` | `PlateValidator` |
| Số track tối đa | 10 | `VehicleTracker.Constants.maxActiveTracks` |
