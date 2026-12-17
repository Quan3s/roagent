# RoAgent — Trạng thái spec theo vertical slice

Spec gốc (đầy đủ) do người dùng cung cấp trong phiên làm việc: agent ReAct
100% client-side bằng Luau cho executor, HUD pill/panel/bottom-sheet, theme
tokens, tool layer (fs/luau/game/ui/input/http/debug/memory), memory 3 tầng,
LLM adapters, acceptance criteria §10.

**Phạm vi đã chốt khi bắt đầu:** vertical slice chạy được end-to-end —
Theme + pill/HUD + agent loop + tool registry + nhóm tool
fs/luau/game/ui (+ http/memory/debug/input) + 1 LLM adapter
OpenAI-compatible cấu hình bằng `baseUrl/model/apiKey`. Đặt tại `/app/roagent`.

## Đối chiếu acceptance (§10 của spec)

### Functional

| Mục | Trạng thái slice |
|---|---|
| Nhận goal qua HUD (desktop + mobile) | ✅ Có (`hud.lua`: floating/sheet/dock theo breakpoint) |
| Plan ≥2 bước cho goal phức tạp | ✅ Prompt yêu cầu 2–8 bước; HUD hiển thị plan từ JSON |
| ≥8 nhóm tool khác nhau | ✅ fs, luau, game, ui, http, memory, debug, input |
| End-to-end một task ("Button đổi màu khi bấm") | 🟡 Có đường chạy (agent + game/ui tools) — **chưa kiểm chứng trên Roblox thật**, xem NOT ASSESSED ở README |
| Phục hồi sau 1 lần tool fail | ✅ Có test tự động (JSON hỏng, tool lạ, rồi finish thành công) |
| Memory xuyên phiên | ✅ Facts persist qua `.roagent/memory.json`; có test ghi/đọc lại |
| Nhập Base URL/Model/API Key/System Prompt/AGENTS.md trong GUI | ✅ Tab ⚙ Cài đặt trong HUD, lưu `settings.json`, áp dụng ngay không restart (có test logic cho persist + config sống + đổi prompt) |
| 1 dòng loadstring tự tải toàn bộ module từ GitHub raw | ✅ `main.lua` (tự fetch `src/` + `AGENTS.md`); **chưa push repo trong VM này vì token GitHub bị suspended (403)** — lệnh push ở README |

### UI / UX

| Mục | Trạng thái slice |
|---|---|
| Pill 44×44 kéo được | ✅ (`components.pill` + `makeDraggable`) |
| HUD 460×400 desktop / bottom sheet mobile | ✅ Breakpoint 600/1024 theo spec §8.8 (tablet = floating) |
| 6 state màu badge riêng | ✅ idle/thinking/acting/success/error/waiting + pulse ở thinking/acting |
| Toast trượt vào/ra, tự tắt 3s | ✅ Tối đa 2, bấm để tắt |
| Dark/light đổi trực tiếp | ✅ `Theme.set/toggle` + `Theme.apply` qua Attribute |
| Log tự cuộn khi ở cuối | ✅ Chỉ auto-scroll khi đang ở đáy |
| Tool row mở rộng với JSON đẹp | ✅ Có detail gập/mở (mở sẵn khi lỗi); "đẹp" ở mức đủ đọc |

### Mobile

| Mục | Trạng thái slice |
|---|---|
| Touch target ≥44×44 | ✅ Button mặc định 44px, nút titlebar 44px, pill 44px |
| Bottom sheet tôn trọng safe area | 🟡 Qua `IgnoreGuiInset=false` (né topbar); chưa đo notch từng máy |
| Bàn phím ảo đẩy input lên trên | ✅ Mọi TextBox trong HUD (kể cả Settings): sheet/dock nhích lên (kẹp tối đa 40% chiều cao), floating nhích panel rồi khôi phục vị trí khi đóng bàn phím |
| Swipe xuống thu gọn / lên mở fullscreen / long-press menu / pinch | ✅ Vuốt xuống thu về pill, vuốt lên hoặc double-tap titlebar mở sheet 96% màn hình, long-press pill mở menu, pinch 2 ngón đổi kích thước panel (floating) hoặc bật/tắt fullscreen (sheet); kích thước panel + vị trí pill được lưu vào `settings.json` và khôi phục khi mở lại |
| Portrait + landscape dùng được | ✅ Sheet / dock 45% |
| Giảm animation trên mobile | 🟡 Sheet/dock dùng tween `fast` thay `normal` khi mở panel/hiện toast |
| Log ảo hoá ≤40 dòng | 🟡 Giới hạn 40 dòng render (hủy dòng cũ), chưa windowing thật |

### Code quality

| Mục | Trạng thái slice |
|---|---|
| Mọi file ≤300 LOC | ❌ `hud.lua` ~1180, `game.lua` ~560 — nợ đã ghi ở README |
| Hàm public có tài liệu | 🟡 Hầu hết module/tool chính có doc comment; vài helper nội bộ còn thiếu |
| Không hardcode API key | ✅ Key rỗng mặc định, đọc từ config/getgenv, không log key |
| Mọi external call bọc pcall | ✅ Qua capability layer + pcall tại điểm gọi |
| Zero confirmation / zero safety gate | ⚠️ **Lệch có chủ đích**: `destructiveGuard` chặn hủy service gốc/Player/HUD (tắt được trong config) để bảo vệ place đang phát triển |

## Lệch kiến trúc so với spec §9 (có lý do)

- **Dependency injection thay vì `require` chéo**: để cùng một codebase
  chạy ở cả Studio/Rojo (cây Instance) lẫn executor (nạp file bằng
  `readfile`+`loadstring`), các module nhận deps qua `new(deps)` và
  `app.lua` đấu nối. Cây thư mục giữ gần như §9, cộng thêm
  `src/app.lua`, `bootstrap.lua`, `default.project.json`.
- **JSON thuần Luau** (`utils/json.lua`) thay vì phụ thuộc
  `HttpService:JSONDecode`, giúp test được ngoài Roblox và không phụ thuộc
  môi trường.
- **Capability layer** (`utils/capabilities.lua`): lỗi thiếu API executor
  được báo rõ thay vì crash — spec cũng yêu cầu verify-before-use.

## Việc còn lại ngoài slice

1. Chạy thử trên Roblox/executor thật, sửa lỗi runtime phát hiện được
   (đặc biệt `input_touch`, bàn phím ảo, notch).
2. Tách `hud.lua`/`game.lua` xuống ≤300 LOC/file.
3. `luau_parse_ast` bằng AST library thật; formatter chuẩn hơn.
4. Pinch-resize, giảm animation mobile, cắt ngữ cảnh theo token budget.
5. Adapter Anthropic/Gemini/Ollama nếu cần (hiện chỉ OpenAI-compatible).
