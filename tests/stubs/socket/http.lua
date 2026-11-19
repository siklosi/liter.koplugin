-- Minimal socket.http stub: answers from http._responses[url] (or *.body/_status).
local http = {}

http._responses = {}
http._requests = {}
http._handler = nil

function http.request(req)
    local url = req.url
    table.insert(http._requests, url)
    local entry = http._responses[url]
    if type(entry) == "function" then
        entry = entry(url, req)
    end
    if entry == nil and http._handler then
        entry = http._handler(url, req)
    end
    if not entry then
        return nil, "connection refused (no stub for " .. tostring(url) .. ")"
    end
    local body = entry.body or ""
    local headers = entry.headers or {}
    if headers["content-length"] == nil then
        headers["content-length"] = tostring(#body)
    end
    if req.sink then
        req.sink(body)
    end
    return 1, entry.status or 200, headers, entry.status_text or "HTTP/1.1 200 OK"
end

return http
