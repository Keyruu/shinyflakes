-- Reduces a Caddy access log entry to the fields the Grafana dashboard uses.
-- Order matters in these lists: Edge and Opera also claim to be Chrome, and
-- Chrome claims to be Safari.
local BOTS = {
  "bot", "crawl", "spider", "slurp", "curl/", "wget/", "python", "go-http-client",
  "okhttp", "java/", "headless", "scan", "gatus", "uptime", "facebookexternalhit",
}
local BROWSERS = {
  { "edg", "Edge" },
  { "opr/", "Opera" },
  { "samsungbrowser", "Samsung Internet" },
  { "firefox/", "Firefox" },
  { "fxios/", "Firefox" },
  { "crios/", "Chrome" },
  { "chrome/", "Chrome" },
  { "safari/", "Safari" },
}
local SYSTEMS = {
  { "android", "Android" },
  { "iphone", "iOS" },
  { "ipad", "iPadOS" },
  { "windows", "Windows" },
  { "mac os x", "macOS" },
  { "cros ", "ChromeOS" },
  { "linux", "Linux" },
}

local function match(ua, list)
  for _, entry in ipairs(list) do
    if ua:find(entry[1], 1, true) then
      return entry[2]
    end
  end
  return "Other"
end

local function device(ua)
  if ua == "" then
    return "Unknown"
  end
  for _, word in ipairs(BOTS) do
    if ua:find(word, 1, true) then
      return "Bot"
    end
  end
  if ua:find("ipad", 1, true) or ua:find("tablet", 1, true) then
    return "Tablet"
  end
  if ua:find("mobile", 1, true) or ua:find("iphone", 1, true) then
    return "Mobile"
  end
  if ua:find("mozilla/", 1, true) then
    return "Desktop"
  end
  return "App"
end

function access_log(_, timestamp, record)
  local request = record.request
  if type(request) ~= "table" then
    return -1, timestamp, record
  end

  local headers = request.headers or {}
  local function header(name)
    return headers[name] and headers[name][1] or ""
  end
  local agent = header("User-Agent")
  local ua = agent:lower()

  return 1, record.ts or timestamp, {
    -- From the file name, because clients can send any Host to a wildcard site
    -- and every value becomes a Loki stream.
    vhost = (record.file:match("access%-(.*)%.log$"):gsub("^https?:__", "")),
    job = "caddy-access",
    client_ip = request.client_ip or request.remote_ip,
    method = request.method,
    host = request.host,
    -- Query strings can hold tokens.
    path = ((request.uri or ""):gsub("%?.*", "")),
    referer = header("Referer"):match("^%w+://([^/?#]+)") or "",
    status = record.status,
    duration = record.duration,
    bytes = record.size,
    user_agent = agent,
    browser = match(ua, BROWSERS),
    os = match(ua, SYSTEMS),
    device = device(ua),
  }
end
