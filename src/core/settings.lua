--!strict
-- ModuleScript: RoAgent > core > settings
-- Lưu/đọc cài đặt người dùng nhập trong GUI (baseUrl/model/apiKey,
-- system prompt, AGENTS.md) xuống settings.json bằng capability
-- filesystem. File này chứa API key nên chỉ nằm trên máy người dùng
-- (đã có trong .gitignore) và không bao giờ được log ra.

local Settings = {}

--- Đọc settings đã lưu. Trả nil nếu chưa có file/đọc lỗi (dùng mặc định).
function Settings.load(cap: any, json: any, path: string): any
	local ok, text = cap.readFile(path)
	if not ok or typeof(text) ~= "string" then
		return nil
	end
	local data, err = json.decode(text :: string)
	if err or typeof(data) ~= "table" then
		return nil
	end
	return data
end

--- Ghi settings xuống đĩa. Trả (true, nil) hoặc (false, err).
function Settings.save(cap: any, json: any, path: string, settings: any): (boolean, string?)
	local encoded, encErr = json.encode(settings)
	if not encoded then
		return false, "encode failed: " .. tostring(encErr)
	end
	local dir = path:match("^(.*)/[^/]+$") or "."
	-- Một số executor tự tạo thư mục khi writefile nên lỗi ensureFolder
	-- không phải là lỗi chết; cứ thử ghi tiếp.
	local _folderOk = cap.ensureFolder(dir)
	local ok, err = cap.writeFile(path, encoded :: string)
	if not ok then
		return false, err or "write failed"
	end
	return true, nil
end

return Settings
