--!strict
-- ModuleScript: RoAgent > prompts > agents_md
-- Bản nhúng của AGENTS.md (dùng cho Studio/Rojo và làm fallback khi
-- executor không đọc được file AGENTS.md trên đĩa/GitHub).
-- Giữ nội dung đồng bộ với AGENTS.md ở thư mục gốc của repo.

local AGENTS_MD = [==[
# AGENTS.md — RoAgent project instructions

RoAgent là coding agent chạy 100% phía client trong Roblox bằng Luau
(executor). Đọc kỹ file này trước khi sửa code.

## Quy tắc bắt buộc (theo skill Luau của project)

- Mọi file mới bắt đầu bằng `--!strict`; mọi biến đều `local`, không global.
- Không dùng `wait`, `spawn`, `delay`, `tick`, `game.Players`. Dùng
  `task.wait`, `task.spawn`, `task.delay`, `os.clock`,
  `game:GetService("...")`.
- Không bịa API/property chưa chắc tồn tại. API executor
  (`readfile`, `loadstring`, `request`, `VirtualInputManager`...) chỉ
  được gọi qua `utils/capabilities.lua` với `pcall` và kiểm tra tồn tại.
- Mọi kết quả `FindFirstChild`/`WaitForChild` phải nil-check.
- GUI dùng builder `create(className, props, children)` với Parent đặt
  cuối; `Font` là `Enum.Font`; button dùng `Activated`; touch target
  tối thiểu 44px; panel chính dùng scale size + `UISizeConstraint`.
- 100% client: không thêm `Script` server. Việc cần server
  (DataStore, RequestAsync) phải báo rõ là không làm được ở client.
- `config.safety.destructiveGuard` mặc định bật: không tắt mặc định này
  trong code nếu không có lý do rõ ràng ghi vào commit/PR.

## Kiến trúc

- Dependency injection: module thuần logic không `require` chéo, nhận
  deps qua constructor; `src/app.lua` là nơi đấu nối duy nhất.
- Hai entry: `src/init.lua` (LocalScript cho Studio/Rojo) và
  `main.lua` (executor: tự tải toàn bộ module từ GitHub raw) +
  `bootstrap.lua` (executor: nạp từ đĩa local).
- LLM là OpenAI-compatible qua `src/llm/openai.lua`, đọc config sống
  (người dùng sửa trong GUI tab Cài đặt là có hiệu lực ngay).

## Kiểm chứng trước khi báo xong

- `luau-compile` mọi file `.lua`.
- `luau tests/logic-test.luau` phải pass toàn bộ.
- Phần Roblox/executor thật không kiểm chứng được trong VM phải ghi rõ
  `NOT ASSESSED`, không được nói là "đã chạy được".
- Không bao giờ log API key; không commit `settings.json` (đã gitignore).
]==]

return AGENTS_MD
