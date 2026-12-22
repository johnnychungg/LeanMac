<div align="center">

<img src="Docs/images/icon.png" alt="Biểu tượng LeanMac" width="112">

# LeanMac

**Chăm sóc pin, giám sát hệ thống và các công cụ Mac hằng ngày trong một app trên thanh menu.**

App gốc, mã nguồn mở cho máy Mac Apple Silicon. Kiểm soát việc sạc, xem Mac đang làm gì, sắp xếp cửa sổ, tinh chỉnh màn hình và dọn dẹp tệp, tất cả trong một popover.

[**Tải về cho macOS**](https://github.com/johnnychungg/LeanMac/releases/latest) · [Tính năng](#tính-năng) · [Phím tắt](#phím-tắt) · [Cài đặt](#cài-đặt) · [Build từ mã nguồn](#build-từ-mã-nguồn)

[![Apple Silicon · macOS 14+](https://img.shields.io/badge/macOS-Apple%20Silicon%20·%2014%2B-black?style=flat-square&logo=apple)](#cài-đặt)
[![GPL-3.0-only](https://img.shields.io/badge/license-GPL--3.0--only-blue?style=flat-square)](LICENSE)

[English](README.md) · **Tiếng Việt** · [日本語](README.ja.md) · [한국어](README.ko.md) · [简体中文](README.zh-Hans.md) · [Español](README.es.md)

<br>

<img src="Docs/images/overview.png" alt="Tổng quan: các ô pin, CPU, RAM, nhiệt độ và màn hình" width="260">&nbsp;
<img src="Docs/images/tools.png" alt="Công cụ: các ô Chống sleep và tính năng cửa sổ" width="260">&nbsp;
<img src="Docs/images/monitor.png" alt="Giám sát phần cứng: các ô CPU, RAM, GPU, pin, SSD, quạt và mạng" width="260">

</div>

*Đây là bản dịch. README tiếng Anh là bản chính thức và có thể được cập nhật mới hơn.*

## Tổng quan nhanh

LeanMac nằm trên thanh menu và mở một popover duy nhất với bốn tab:

| Tab | Bạn sẽ thấy gì ở đó |
| --- | --- |
| **Tổng quan** | Pin, CPU, RAM và nhiệt độ dưới dạng ô, nút Chống sleep và chụp màn hình chỉ một lần bấm, cùng các màn hình của bạn |
| **Phần cứng** | **Pin**: chăm sóc pin và giới hạn sạc · **Màn hình**: độ sáng, độ phân giải và hiệu chỉnh · **Giám sát**: số liệu trực tiếp và cảm biến |
| **Công cụ** | **Tiện ích** (Chống sleep, công cụ cửa sổ, Finder cắt / dán, Giảm hiệu ứng) · Mục **Khởi động** · **Tiến trình** theo mức dùng năng lượng |
| **Dọn dẹp** | **Dọn rác** · **Gỡ app** kèm tệp còn sót lại · **Tệp lớn** |

App viết bằng Swift, miễn phí và mã nguồn mở, không cần tài khoản, không quảng cáo, không thuê bao. Mọi tính năng đều là tùy chọn: bật những gì bạn cần và cấp quyền khi dùng đến.

## Tính năng

### 🔋 Pin

- **Khóa sạc.** Đặt cùng mức giới hạn 80–100% như **System Settings → Battery** trên các máy Mac được hỗ trợ. macOS vẫn áp dụng giới hạn này khi LeanMac đã đóng và không cần helper. Trên phần cứng được hỗ trợ khác, LeanMac quản lý việc sạc qua SMC helper tùy chọn.
- **Giữ pin quanh một mức.** Chọn 50–70% theo bước 5 điểm trên các máy Mac tương thích có helper. LeanMac có thể xả pin khi đang cắm sạc để về đúng khoảng. macOS tiếp quản khi Mac ngủ hoặc khi thoát LeanMac.
- **Đưa pin về giới hạn sau khi sạc đầy.** Khi macOS làm mới chỉ số pin ở mức 100%, LeanMac chạy bằng pin cho tới khi về lại mức giới hạn. Cần helper.
- **Sạc đầy 100% tạm thời.** Sạc đầy một lần, ví dụ trước chuyến đi, rồi quay lại mức giới hạn (bộ giới hạn do LeanMac quản lý).
- **Hiệu chuẩn pin.** Chạy ngay hoặc tự động mỗi 30, 45 hoặc 60 ngày: xả về 20%, sạc lên 100%, nghỉ 15 phút, rồi quay lại mức khóa sạc. Có helper thì LeanMac chạy trọn chu kỳ khi vẫn cắm sạc; nếu không, app sẽ báo bạn lúc nào cần rút và cắm lại sạc.
- **Gập máy vẫn chạy.** Giữ Mac hoạt động khi gập nắp, để dùng màn hình ngoài hoặc tải tệp lâu. Tính năng này cũng chặn ngủ khi không hoạt động. Nó tự tắt khi pin còn 10%, khi LeanMac thoát hoặc bị crash, và trong vòng khoảng 10 giây sau khi rút sạc nếu bạn giới hạn nó chỉ chạy khi cắm adapter (dock mất kết nối thoáng qua thường không làm tắt). Cần helper. Nếu tính năng tự tắt khi nắp đang gập và máy chạy pin, Mac sẽ đi ngủ. Đừng cho Mac đang chạy và gập nắp vào túi.
- **Sleep Guard.** Tắt Bluetooth khi gập nắp để tránh Dark Wake và nóng máy ngầm, bật lại khi thức dậy, và cho bạn báo cáo pin đã hao bao nhiêu trong lúc ngủ (bỏ qua những lần ngủ dưới 5 phút).
- **Chi tiết và lịch sử.** Sức khỏe và độ chai tính từ dung lượng macOS ghi hằng ngày cho pin, so với dung lượng thiết kế (ổn định hơn số đo trực tiếp; Cài đặt hệ thống có thể hiện phần trăm khác), dung lượng thiết kế và dung lượng hiện tại tính bằng mAh, số chu kỳ sạc, nhiệt độ, công suất adapter, thời gian còn lại và lịch sử sạc có phân trang mà bạn có thể xóa.
- **Cảnh báo.** Thông báo khi pin yếu (20% và 10%), khi pin nóng hơn 38 °C, khi dùng màn hình ngoài lúc chạy pin (một lần mỗi lần rút sạc), và khi một app giữ máy thức lúc chạy pin sau khi màn hình đã tắt 10 phút.

### 🖥️ Màn hình

- **Độ sáng cho mọi màn hình.** Màn hình tích hợp và màn hình ngoài đều có thanh trượt riêng. ⌘F1 / ⌘F2 đổi độ sáng màn hình đang có con trỏ và hiện chỉ báo trên màn hình.
- **Độ phân giải và tần số quét.** Chọn chế độ HiDPI hoặc gốc và mọi tần số quét macOS hỗ trợ. Thay đổi nào bạn không xác nhận sẽ tự hoàn tác sau 15 giây.
- **Hiệu chỉnh màn hình.** Phân tích tất cả màn hình đang kết nối và đồng bộ kích thước giao diện cùng tần số quét chỉ trong một bước, với cùng cơ chế an toàn xác nhận-hoặc-hoàn-tác.

<p align="center"><img src="Docs/images/displays.png" alt="Phần cứng → Màn hình: độ sáng, độ phân giải, tần số quét và Hiệu chỉnh màn hình" width="240"></p>

### 📊 Giám sát

- **Ô số liệu trực tiếp.** Mức dùng và nhiệt độ CPU, áp lực RAM (ⓘ giải thích cách ước tính) kèm nhiệt độ RAM hoặc bộ nhớ đã dùng / tổng, GPU, pin, dung lượng SSD, tốc độ quạt và tốc độ mạng lên/xuống. Ô nào cũng có đồ thị: hoạt động gần đây vẽ thành đường, mức sử dụng vẽ thành thanh.
- **Nhiệt độ trong nháy mắt.** Trạng thái nhiệt, tình trạng giảm xung (throttling) và điểm nóng nhất. **Xem tất cả cảm biến** mở danh sách có thể tìm kiếm gồm mọi cảm biến nhiệt độ.
- **Số liệu trên thanh menu.** Chỉ hiện biểu tượng, một bộ thông số gọn có sẵn hoặc bộ số liệu tùy chọn cạnh biểu tượng LeanMac.

### 🪟 Cửa sổ, chụp màn hình và tiện ích

- **Chia cửa sổ.** Nửa màn hình, góc, phóng to, căn giữa và khôi phục bằng bàn phím, và chuyển cửa sổ sang màn hình kế tiếp hoặc trước đó. Xem [Phím tắt](#phím-tắt).
- **Chuyển cửa sổ có thumbnail.** ⌘Tab hiện thumbnail trực tiếp, kể cả cửa sổ đã thu nhỏ. Dùng phím mũi tên để di chuyển trong lưới, **W** để đóng cửa sổ, **Q** để thoát app của nó và **Esc** để hủy. Có thể chỉ hiện cửa sổ trên màn hình hiện tại.
- **Chụp màn hình có chú thích.** Bấm ⌘⇧4 hoặc F4, kéo chọn vùng (giữ Space để di chuyển vùng, Tab để đổi màn hình), rồi thêm mũi tên, hình chữ nhật, nét bút hoặc bút dạ quang và chữ, làm mờ pixel hoặc che thông tin. Sao chép bằng ⌘C, lưu vào `Downloads/Screenshots` bằng ⌘S, hoàn tác bằng ⌘Z.
- **Finder cắt / dán.** ⌘X rồi ⌘V để di chuyển tệp trong Finder. Esc để hủy.
- **Chống sleep.** Trong 15 phút, 30 phút, 1 hoặc 2 giờ, hoặc không giới hạn, từ tab Tổng quan hoặc Công cụ.
- **Giảm hiệu ứng.** Một công tắc cho Reduce Motion, Reduce Transparency và hiệu ứng cửa sổ nhẹ hơn. Tắt đi sẽ khôi phục thiết lập trước đó của bạn.
- **Mục khởi động.** Xem và tắt các Launch Agent của bên thứ ba, tùy chọn hiện cả mục của Apple, hoặc mở nhanh Login Items của macOS.
- **Tiến trình.** Các app đang dùng nhiều năng lượng nhất lúc này, kèm nút thoát.
- **Cảnh báo Secure Input.** Nếu một app chặn phím tắt bằng Secure Input, LeanMac sẽ nêu tên app đó để bạn biết cần thoát app nào.

### 🧹 Dọn dẹp

- **Dọn rác.** Cache của app, log và báo cáo crash, Thùng rác và Xcode DerivedData nếu có. Dấu **≥** trước dung lượng Thùng rác nghĩa là Finder chỉ đo được một phần các mục. Khi chọn Thùng rác, việc dọn là vĩnh viễn: toàn bộ Thùng rác được dọn sạch, hoặc chỉ những mục trong Thùng rác bạn chọn bị xóa, và cache hoặc log được chọn cùng cũng bị xóa.
- **Gỡ app.** Tìm app của bạn; mỗi dòng hiện dung lượng app cộng với các tệp liên quan tìm được. LeanMac thoát app nếu đang mở, chuyển cả hai vào Thùng rác và gỡ app khỏi Dock. Các container được macOS bảo vệ và những kết quả khớp không chắc chắn được giữ nguyên, còn các mục không chuyển được có thể mở ra trong Finder.
- **Tệp lớn.** Tìm các tệp lớn hơn kích thước bạn chọn trong các thư mục cá nhân và chuyển những tệp bạn chọn vào Thùng rác.

Mọi thứ khác đều được chuyển vào Thùng rác nên có thể khôi phục.

### 🎨 Giao diện và cảm giác

- **Bố cục Bento.** Các ô kính nhiều kích thước nằm trên nền ánh xanh lá dịu. Màu luôn có ý nghĩa: đồ thị màu xanh lá, và ô chỉ chuyển sang vàng hổ phách, cam hoặc đỏ khi chỉ số bất thường. Số liệu lớn dùng chữ số bo tròn, đều độ rộng.
- **Thanh tab nổi.** Thanh dạng viên thuốc với chỉ báo trượt để chuyển tab. Nội dung mờ dần phía trên thanh thay vì cuộn xuống bên dưới.
- **Vừa với màn hình của bạn.** Popover rộng 400 point và cao dần theo chiều cao màn hình, tối đa 720 point.
- **Tôn trọng thiết lập của bạn.** Giao diện Sáng, Tối hoặc tự động; cỡ chữ Nhỏ, Mặc định hoặc Lớn; khi bật **Reduce motion** trong System Settings, hiệu ứng trượt chuyển thành mờ dần nhanh.
- **Ngôn ngữ.** Tiếng Anh, tiếng Việt, tiếng Nhật, tiếng Trung giản thể, tiếng Hàn và tiếng Tây Ban Nha.

<p align="center">
<img src="Docs/images/overview.png" alt="Tổng quan ở giao diện Tối" width="240">&nbsp;
<img src="Docs/images/overview-light.png" alt="Tổng quan ở giao diện Sáng" width="240">
</p>

## Phím tắt

Dưới đây là các phím tắt mặc định. Bạn có thể đổi, thêm hoặc tắt bất kỳ phím tắt nào trong **Cài đặt → Phím tắt**; LeanMac sẽ cảnh báo những tổ hợp trùng với macOS hoặc trùng nhau. Phím tắt cửa sổ cần quyền Trợ năng (Accessibility).

| Thao tác | Mặc định |
| --- | --- |
| Nửa trái / phải / trên / dưới | ⌃⌥← / ⌃⌥→ / ⌃⌥↑ / ⌃⌥↓ |
| Góc trên trái / trên phải / dưới trái / dưới phải | ⌃⌥U / ⌃⌥I / ⌃⌥J / ⌃⌥K (hoặc phím số 7 / 9 / 1 / 3) |
| Phóng to · căn giữa · khôi phục | ⌃⌥↩ · ⌃⌥C · ⌃⌥⌫ |
| Màn hình kế tiếp / trước đó | ⌥⌘→ hoặc ⌥⌘↑ / ⌥⌘← hoặc ⌥⌘↓ |
| Chuyển cửa sổ | ⌘Tab hoặc ⌥Tab (thêm ⇧ để đi ngược lại) |
| Chụp màn hình có chú thích | ⌘⇧4 hoặc F4 |
| Độ sáng màn hình đang có con trỏ | ⌘F1 / ⌘F2 |

Nếu ⌘⇧4 vẫn mở công cụ chụp màn hình của macOS, hãy tắt **Save picture of selected area as a file** trong **System Settings → Keyboard → Keyboard Shortcuts → Screenshots**.

## Cài đặt

**Yêu cầu:** máy Mac Apple Silicon chạy macOS 14 Sonoma trở lên. Một số tính năng điều khiển phần cứng và sạc phụ thuộc vào đời máy và phiên bản macOS.

1. Tải file DMG từ [GitHub Releases](https://github.com/johnnychungg/LeanMac/releases/latest).
2. Mở file và kéo **LeanMac.app** vào **Applications**.
3. Mở LeanMac. App được tự ký và chưa được Apple notarize. Nếu macOS chặn lần mở đầu tiên, vào **System Settings → Privacy & Security** và chọn **Open Anyway**.
4. Mở **Cài đặt → Quyền hệ thống** và cấp quyền cho các tính năng bạn dùng.

| Quyền | Dùng cho |
| --- | --- |
| Trợ năng (Accessibility) | Chia cửa sổ, chuyển cửa sổ, Finder cắt / dán và phím tắt toàn cục |
| Ghi màn hình | Thumbnail cửa sổ và chụp màn hình có chú thích |
| Bluetooth | Sleep Guard |
| Phê duyệt của quản trị viên | Cài đặt hoặc gỡ SMC helper tùy chọn |

### SMC helper tùy chọn

Helper là một script nhỏ được cài khi bạn phê duyệt bằng quyền quản trị viên. Một mục sudoers riêng cho người dùng của bạn chỉ cho phép LeanMac chạy các lệnh cố định của nó. Helper bật các tính năng điều khiển adapter, sạc do LeanMac quản lý, giữ pin ở mức thấp hơn, xả pin khi đang cắm sạc và chế độ gập máy vẫn chạy. Khóa sạc của macOS hoạt động mà không cần helper. Khi một phiên bản LeanMac mới đi kèm helper mới hơn, **Phần cứng → Pin** sẽ hiện **Cần cập nhật Helper SMC**; cài lại chỉ cần phê duyệt một lần. Bạn có thể gỡ helper bất cứ lúc nào trong **Cài đặt → Nâng cao**.

### Các mục trong Cài đặt

**Chung** gồm ngôn ngữ, giao diện, cỡ chữ và khởi động cùng macOS. **Cập nhật** kiểm tra và cài phiên bản mới. **Chẩn đoán** sao chép báo cáo để gửi kèm khi báo lỗi. **Giới thiệu LeanMac** hiện phiên bản, giấy phép và có nút Thoát.

## Cập nhật, quyền riêng tư và bảo mật

LeanMac chỉ truy cập mạng cho hai việc. Việc kiểm tra cập nhật chỉ kết nối tới GitHub. Báo cáo crash và lỗi được gửi tới máy chủ báo cáo riêng của LeanMac: crash và lỗi bất thường được gửi tự động, còn **Cài đặt → Báo lỗi…** cho phép bạn mô tả sự cố và đính kèm ảnh chụp màn hình. Báo cáo gồm log của LeanMac, phiên bản app và macOS cùng đời máy Mac; tên, thư mục home, tên máy tính, số serial, e-mail và địa chỉ mạng của bạn được xóa ngay trên Mac trước khi gửi, và chỉ người bảo trì mới đọc được báo cáo. Tắt báo cáo tự động trong **Cài đặt → Chẩn đoán**. Trước khi cài bản cập nhật, LeanMac xác minh metadata đã ký, checksum của bản tải về và danh tính ký của app. LeanMac kiểm tra khi khởi động rồi mỗi giờ một lần, tự cài phiên bản mới khi cửa sổ của nó đang đóng, sau đó báo cho bạn biết app đã được cập nhật. Tắt tự động cài trong **Cài đặt → Cập nhật**; khi đó LeanMac sẽ hiện nút **Cập nhật** cạnh tên app mỗi khi có phiên bản mới. Bản tự build được cập nhật bằng cách build lại từ mã nguồn.

Một số tính năng phần cứng dựa vào giao diện riêng (private) của macOS và có thể ngừng hoạt động sau khi cập nhật hệ điều hành hoặc trên đời máy khác. Xem [chính sách bảo mật](.github/SECURITY.md), thiết kế cơ chế cập nhật ([ADR 0004](Docs/adr/0004-update-check.md), [ADR 0005](Docs/adr/0005-automatic-update-install.md)) và [thông báo bên thứ ba](Docs/third-party.md).

## Build từ mã nguồn

```bash
git clone https://github.com/johnnychungg/LeanMac.git
cd LeanMac
./Scripts/setup-signing-identity.sh   # once: creates the signing identity
./build.sh                            # builds, installs to /Applications and launches
```

Hãy luôn dùng cùng một danh tính ký để macOS giữ lại các quyền đã cấp giữa các lần build.

| Lệnh | Mục đích |
| --- | --- |
| `./build.sh --no-run` | Đóng gói `build/LeanMac.app` mà không cài đặt |
| `./build.sh --dev --no-run` | Bản build cho người đóng góp: không có helper, không ghi SMC |
| `swift test` | Unit test (cần Xcode đầy đủ) |
| `LEANMAC_SNAPSHOT_DIR=/path swift test --filter UISnapshotTests` | Render mọi màn hình ra PNG ở giao diện Sáng và Tối với dữ liệu pin giả |

Log của app được ghi vào `~/Library/Logs/LeanMac/leanmac.log`.

## Đóng góp

Hãy bắt đầu với [hướng dẫn đóng góp](.github/CONTRIBUTING.md) và [tổng quan kiến trúc](Docs/ARCHITECTURE.md). Dùng [GitHub Issues](https://github.com/johnnychungg/LeanMac/issues) để báo lỗi và góp ý tưởng, và [chính sách bảo mật](.github/SECURITY.md) cho các báo cáo kín. Người dịch có thể làm theo [hướng dẫn bản địa hóa](App/Bundle/Localization/README.md). Người bảo trì sẽ tìm thấy [nhật ký thay đổi](Docs/CHANGELOG.md) và [quy trình phát hành](Docs/releasing.md) trong repository.

## Giấy phép

LeanMac được phân phối theo giấy phép [GPL-3.0-only](LICENSE). Đây là phiên bản đã sửa đổi của [HyperMac](https://github.com/mrgoose000000-gif/HyperMac) v1.9.8 (GPL-3.0), được thay đổi từ ngày 2026-11-26 trở đi. Ghi nhận tác giả và giấy phép của mã nguồn đi kèm được liệt kê trong [thông báo bên thứ ba](Docs/third-party.md).
