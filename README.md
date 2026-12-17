# RoAgent — AI Agent cho Roblox (Luau, 100% client-side)

RoAgent là coding agent chạy hoàn toàn phía client trong Roblox: nhận mục
tiêu qua HUD, gọi LLM (định dạng OpenAI) theo vòng ReAct, và thực thi bằng
tool layer — filesystem, chạy Luau, thao tác Instance, điều khiển HUD,
HTTP, memory, debug, input ảo. Không có `Script` server nào trong project.

> **Phạm vi bản này là vertical slice end-to-end** (theo lựa chọn "Vertical
> slice"), không phải toàn bộ spec. Trạng thái từng mục acceptance xem
> [SPEC.md](SPEC.md).

## Cấu trúc

```
roagent/
├── main.lua                 Entry executor qua GitHub raw: 1 dòng loadstring tải toàn bộ module
├── bootstrap.lua            Entry cho executor: nạp src/ bằng readfile+loadstring
├── AGENTS.md                Project instructions mặc định (GUI Settings nạp & sửa được)
├── default.project.json     Map Rojo cho Studio
├── src/
│   ├── init.lua             LocalScript entry cho Studio/Rojo
│   ├── app.lua              Đấu nối Theme/Memory/HUD/Tools/LLM/Agent
│   ├── config.lua           ← SỬA Ở ĐÂY: baseUrl, model, apiKey...
│   ├── core/agent.lua       Vòng ReAct + failure policy
│   ├── core/memory.lua      Short-term / working / long-term (.roagent/memory.json)
│   ├── llm/openai.lua       Adapter OpenAI-compatible (custom baseUrl/model/apiKey)
│   ├── prompts/system.lua   System prompt canonical
│   ├── tools/               fs, luau, game, ui, http, memory, debug, input + registry
│   ├── ui/theme.lua         Tokens dark/light + đổi theme qua Attribute
│   ├── ui/components.lua    Builder create() (Parent last), pill, drag
│   └── ui/hud.lua           Pill 44x44, panel, bottom sheet/dock, log, toast
├── tests/logic-test.luau    Test logic thuần (chạy bằng Luau CLI)
└── SPEC.md                  Đối chiếu acceptance criteria của spec
```

Kiến trúc dùng **dependency injection**: module thuần logic không `require`
chéo mà nhận deps (capability, json, hud, memory...) qua constructor, để một
codebase chạy được cả hai entry (Studio/Rojo đặt module trong cây Instance;
executor nạp file từ đĩa). `app.lua` là nơi đấu nối duy nhất.

## Icons: SVG → PNG → asset ID trong Roblox

Roblox GUI không render SVG trực tiếp (`ImageLabel` chỉ nhận ảnh raster
đã upload thành `rbxassetid`), nên icon được làm theo pipeline:

1. Source art vector nằm ở `assets/icons/*.svg` (22 icon nét trắng,
   nền trong suốt, viewBox 24×24). Sửa SVG xong chạy lại:
   ```bash
   python3 tools/make_icons.py   # sinh lại SVG + PNG 96×96 vào assets/icons/png/
   ```
2. Upload từng file PNG lên Roblox Creator Dashboard
   (Development Items → Decals) để lấy asset ID.
3. Điền ID vào `src/config.lua` → `ui.iconAssets`, ví dụ:
   ```lua
   iconAssets = {
       robot = "rbxassetid://123456789",
       gear = "rbxassetid://...",
       -- log, tools, memory, target, thought, prompt, agents, send,
       -- save, reset, theme, link, key, model, check, info, bug,
       -- fullscreen, close, minus
   }
   ```

HUD dùng `ImageLabel` khi có ID, để trống `""` thì tự fallback emoji —
repo chạy ngay không cần điền gì. Muốn đổi màu icon: sửa
`stroke="#FFFFFF"` trong `tools/make_icons.py` rồi chạy lại bước 1.
Riêng các ký hiệu typographic nhỏ (✓/▸/○ trong plan chips, ● chấm trạng
thái, ✓/✗ đầu toast) giữ dạng chữ vì chúng là dấu câu trạng thái chứ
không phải icon hình.

## Chạy thử

### Cách A1 — GitHub raw (khuyên dùng, chỉ 1 dòng)

Repo chứa toàn bộ module; `main.lua` tự tải mọi file trong `src/` +
`AGENTS.md` từ GitHub raw rồi khởi động, không cần tải thư mục về máy:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Quan3s/roagent/main/main.lua"))()
```

Thay `Quan3s` bằng username/tổ chức sở hữu repo. `--main.lua` có sẵn
`BASE_URL` ở đầu để sửa trực tiếp, hoặc ghi đè trước khi chạy:

```lua
getgenv().RoAgentBaseUrl = "https://raw.githubusercontent.com/Quan3s/roagent/main/"
loadstring(game:HttpGet("https://raw.githubusercontent.com/Quan3s/roagent/main/main.lua"))()
```

Sau khi pill hiện, mở HUD → tab **⚙ Cài đặt** để nhập Base URL / Model /
API Key / System Prompt / AGENTS.md và bấm **Lưu** (dưới đây).

### Cách A2 — Executor + file local

1. Đặt thư mục `roagent/` vào thư mục làm việc của executor.
2. Trong executor chạy:
   ```lua
   loadstring(readfile("roagent/bootstrap.lua"))()
   ```
   Đổi tên/đường dẫn thư mục thì đặt `getgenv().RoAgentRoot = "đường/dẫn"`.
3. Pill 🤖 hiện góc dưới-phải. Bấm để mở HUD (hoặc phím `RightControl`),
   gõ nhiệm vụ, bấm **Send**.

### Nhập cấu hình ngay trong GUI (không cần sửa file)

Mở tab **⚙ Cài đặt** trong HUD:

- **🔗 Base URL** — endpoint OpenAI-compatible, vd `https://api.openai.com/v1`
  hoặc gateway tự dựng. Adapter tự thêm `/chat/completions` nếu thiếu.
- **🧩 Model** và **🔑 API Key** của provider.
- **🧾 System Prompt** — toàn bộ prompt định danh/hành vi của agent.
- **📋 AGENTS.md** — project instructions, được gắn thêm vào system
  prompt dưới dạng mục `# AGENTS.md — project instructions`.

Bấm **💾 Lưu & áp dụng ngay**: giá trị có hiệu lực ngay cho phiên hiện tại
(adapter LLM đọc config sống, agent nhận prompt mới) và được ghi xuống
`roagent/.roagent/settings.json` để lần sau tự nạp. Nút **↺ Đặt lại mặc
định** điền lại giá trị trong `src/config.lua` + prompt/AGENTS.md mặc định
(chưa lưu cho tới khi bấm Lưu).

Ngoài GUI, config mặc định vẫn sửa được trong `src/config.lua`, hoặc ghi
đè bằng `getgenv().RoAgentConfig = { llm = {...} }` trước khi chạy loader
(merge nông theo từng nhóm; giá trị đã lưu trong GUI thắng mặc định file).

### Cách B — Roblox Studio (Rojo)

```bash
rojo serve   # hoặc: rojo build -o roagent.rbxl
```

Mở place, Play (F5): `StarterPlayerScripts > RoAgent` chứa LocalScript
`init` + các ModuleScript theo cây thư mục `src/`. Pill và panel hoạt động,
tool `game_*`/`ui_*` dùng được.

**Lưu ý trung thực:** Studio/executor-client thường **không** có
`request()`/`readfile`/`loadstring`. Ở Studio thuần, gửi goal sẽ log lỗi
`request() unavailable...` — đó là capability guard hoạt động đúng thiết kế,
không phải crash. Muốn gọi LLM thật thì dùng Cách A (executor có `request`).
`HttpService:RequestAsync` là server-only nên client không dùng được cho LLM.

## Test trong Studio/executor

1. **HUD**: pill 44×44 hiện, kéo được; tap mở panel 460×400; `RightControl`
   đóng/mở; nút ⚙ đổi dark/light ngay không reload; nút × thu về pill.
2. **Goal mẫu end-to-end** (điện thoại + PC đều thử):
   *"Tạo một TextButton ở giữa màn hình, khi bấm vào đổi màu nền ngẫu nhiên"*
   — kỳ vọng: log hiện plan + từng tool call, GUI xuất hiện và đổi màu khi
   bấm, toast "✓ ...". Agent sẽ dùng `game_create_instance` và có thể dùng
   `luau_eval` (chỉ executor).
3. **Mobile**: thu nhỏ cửa sổ <600px chiều ngang + dọc → bottom-sheet 82%
   chiều cao neo đáy (không che topbar, hàng nhập chừa đệm home-indicator);
   vuốt xuống ở thanh tiêu đề để thu về pill, vuốt lên/double-tap thanh tiêu
   đề để mở sheet gần toàn màn hình, pinch 2 ngón để resize panel; focus ô
   nhập khi bàn phím ảo mở → HUD nhích lên để ô nhập không bị che.
4. **Memory**: gửi goal bắt agent nhớ một fact (`memory_store`), đóng/mở
   lại executor, hỏi recall — fact còn trong `roagent/.roagent/memory.json`.
5. **Settings GUI**: mở tab ⚙ Cài đặt, nhập Base URL/Model/API Key thật,
   sửa System Prompt, bấm Lưu — gửi một goal và xem log gọi LLM dùng đúng
   model/key mới; khởi động lại executor và mở tab Cài đặt để xác nhận
   giá trị được nạp từ `settings.json`.

## Đẩy lên GitHub (để dùng Cách A1)

Repo đã sẵn sàng để push (`.gitignore` chặn `settings.json`/`memory.json`).
Trên máy có token GitHub hoạt động:

```bash
cd roagent
gh repo create roagent --public --source . --push
# Sau đó sửa Quan3s trong main.lua (dòng BASE_URL) cho đúng tài khoản
# sở hữu repo rồi push lại lần nữa:
git add main.lua && git commit -m "Fill GitHub owner in main.lua BASE_URL" && git push
```

> Trong VM của phiên phát triển này, token GitHub bị hệ thống treo
> (HTTP 403 "account was suspended") nên chưa tự push được. Khi token
> khôi phục, chạy đúng 2 lệnh trên là tài khoản sở hữu repo sẽ là
> `Quan3s` cần thay trong mọi ví dụ `loadstring(game:HttpGet(...))`.

## Kiểm chứng đã chạy (trong VM này)

| Kiểm tra | Kết quả |
|---|---|
| `luau-compile` mọi file `.lua` (Luau 0.750) | ✅ PASS — không lỗi cú pháp |
| `luau tests/logic-test.luau` | ✅ 46/46 PASS (JSON roundtrip, memory persist/recall, fs/luau tools, agent loop + recovery + maxSteps, settings persist, OpenAI đọc config sống khi sửa tại chỗ, `setSystemPrompt`) |
| `luau-analyze` khối logic thuần | ⚠️ Còn nhiễu từ pattern class `self:any` + thiếu định nghĩa globals Roblox trong standalone; xem mục dưới |

Chạy lại test:

```bash
cd roagent
luau tests/logic-test.luau   # cần Luau CLI: https://github.com/luau-lang/luau/releases
```

### NOT ASSESSED (chưa có Roblox/executor trong VM)

- Render thật của HUD: tween pill/panel/toast, kéo-thả, swipe, bàn phím ảo,
  notch/safe-area trên thiết bị thật.
- API executor thật: `readfile/writefile/listfiles/loadstring/request`,
  `VirtualInputManager` (đặc biệt `input_touch` — bản client chuẩn không có
  `SendTouchEvent`, tool sẽ báo unsupported thay vì giả vờ thành công).
- Cuộc gọi LLM thật tới provider của bạn (chỉ test bằng LLM giả có kịch bản
  trả lời cố định).
- `luau-analyze` với bộ định nghĩa đầy đủ của Roblox: trong Studio, Script
  Analysis có thể vẫn báo vài lỗi type quanh pattern class (`self` kiểu
  `unknown` trong `memory.lua`, suy luận tham số của deps `any` trong
  `agent.lua`). Đây là lỗi phân tích tĩnh, không ngăn script chạy; xử lý
  triệt để cần chuyển các class sang kiểu `self` tường minh — nằm trong nợ
  kỹ thuật dưới đây.

## Giới hạn & nợ kỹ thuật đã biết

- **File quá dài so với mục tiêu ≤300 LOC của spec**: `src/ui/hud.lua`
  (~1180 dòng) và `src/tools/game.lua` (~560 dòng). Kế hoạch tách sau slice:
  `hud_build.lua`/`hud_api.lua`/`hud_layout.lua`, và tách value-codec của
  game tools thành `tools/game_values.lua`.
- `luau_parse_ast` chưa có (cần thư viện AST ngoài) — tool trả lỗi rõ ràng.
- `luau_format` là heuristic thụt lề, không phải formatter chuẩn.
- Plan chips cuộn ngang ở mọi breakpoint (spec: dọc trên điện thoại).
- Context menu của pill rút gọn còn 2 mục (đổi theme, mở HUD).
- Chưa có pinch-to-resize; token budget mới ước lượng chứ chưa cắt ngữ cảnh.
- Virtualized log: giới hạn 40 dòng render (dòng cũ bị hủy khỏi GUI),
  chưa phải windowing thật.

## Bảo mật & an toàn khi dùng

- `config.safety.destructiveGuard = true` (mặc định): chặn hủy service gốc
  (`Workspace`, `Players`...), mọi `Player`, và chính HUD — đây là lớp bảo
  vệ có chủ đích để agent không phá hỏng place, lệch khỏi phần "zero
  friction" của spec. Tắt được trong config nếu bạn chủ động chịu rủi ro.
- API key nằm trong `config.lua`, `getgenv()`, hoặc — khi nhập trong GUI —
  file local `roagent/.roagent/settings.json` (đã đưa vào `.gitignore`,
  đừng chia sẻ file này). Key không bao giờ ghi vào log/lỗi; adapter cũng
  không đưa key vào thông báo lỗi.
- Chỉ chạy trong place của bạn / môi trường phát triển bạn tin tưởng:
  `luau_eval`, `game_set_property`, `fs_write` thực thi thật trên client.
- Không anti-cheat bypass, không can thiệp người chơi khác — đúng tinh thần
  mục SECURITY của spec.
