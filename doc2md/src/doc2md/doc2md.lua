type ConvertRequest = {
    bytes: string?,
    url: string?,
}

type ConvertOptions = {
    extract_images: boolean?,
    page_markers: boolean?,
}

type Settings = {
    extract_images: boolean,
    page_markers: boolean,
}

type Marker = {
    kind: string,
    number: integer,
    name: string?,
    start: integer,
    finish: integer,
}

type Image = {
    page: integer?,
    name: string,
    data: string,
}

type Document = {
    markdown: string,
    images: { Image },
}

type Runtime = {
    funcs: any?,
    http_client: any?,
}

local PREFIX = "kickside.convert.doc2md: "
local CONVERTER = "kickside.convert.doc2md:converter"
local PAGE_RESOURCES = "kickside.convert.doc2md:page_resources"

local MAX_INPUT_BYTES = 128 * 1024 * 1024
local DOWNLOAD_TIMEOUT = "30s"
local BLOCKED_HOSTNAMES: { [string]: boolean } = {
    ["localhost"] = true,
    ["localhost.localdomain"] = true,
    ["169.254.169.254"] = true,
    ["100.100.100.200"] = true,
    ["metadata.google.internal"] = true,
    ["metadata.azure.internal"] = true,
    ["metadata.aws.internal"] = true,
    ["metadata.goog"] = true,
    ["instance-data"] = true,
}

local function parse_canonical_ipv4(s: string): (integer?, integer?, integer?, integer?)
    local a, b, c, d = s:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
    if not a or not b or not c or not d then return nil, nil, nil, nil end
    for _, part in ipairs({ a, b, c, d }) do
        if #part > 1 and part:sub(1, 1) == "0" then return nil, nil, nil, nil end
    end
    local o1, o2, o3, o4 = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
    if not o1 or not o2 or not o3 or not o4 then return nil, nil, nil, nil end
    if o1 > 255 or o2 > 255 or o3 > 255 or o4 > 255 then return nil, nil, nil, nil end
    return math.floor(o1), math.floor(o2), math.floor(o3), math.floor(o4)
end

local function is_noncanonical_ipv4(host: string): boolean
    if host:match("^%d+$") or host:match("^0x[%da-f]+$") then
        return true
    end
    local all_numeric = true
    local count = 0
    for seg in host:gmatch("[^%.]+") do
        count = count + 1
        if not seg:match("^%d+$") and not seg:match("^0x[%da-f]+$") then
            all_numeric = false
            break
        end
    end
    if all_numeric and count >= 1 then
        local o1 = parse_canonical_ipv4(host)
        return o1 == nil
    end
    return false
end

local function is_public_url(url: any): (boolean, string?)
    if type(url) ~= "string" then return false, "url must be a string" end
    if url:find("[%z\1-\31\127%s]") then return false, "url host is not allowed" end
    local scheme, host = url:match("^(%a[%w+.-]*)://([^/:?#%[]*)")
    if not scheme then return false, "url must be an http(s) URL" end
    scheme = scheme:lower()
    if scheme ~= "http" and scheme ~= "https" then
        return false, "url must be an http(s) URL"
    end
    if url:find("://[^/]*@") or url:find("://%[") then
        return false, "url host is not allowed"
    end
    if not host or host == "" then return false, "url host is missing" end
    host = host:lower():gsub("%.+$", "")
    if host == "" or BLOCKED_HOSTNAMES[host] or host == "0.0.0.0" then
        return false, "url host is not allowed"
    end
    if is_noncanonical_ipv4(host) then
        return false, "url host is not allowed"
    end
    local a, b, c = parse_canonical_ipv4(host)
    if a and b and c then
        if a == 127 or a == 10 or a == 0 or a >= 224
            or (a == 100 and b >= 64 and b <= 127)
            or (a == 169 and b == 254)
            or (a == 172 and b >= 16 and b <= 31)
            or (a == 192 and b == 0 and c == 0)
            or (a == 192 and b == 0 and c == 2)
            or (a == 192 and b == 168)
            or (a == 198 and (b == 18 or b == 19))
            or (a == 198 and b == 51 and c == 100)
            or (a == 203 and b == 0 and c == 113) then
            return false, "url host is not allowed"
        end
    elseif not host:find("%.") or host:find("%.localhost$") or host:find("%.internal$") or host:find("%.local$") then
        return false, "url host is not allowed"
    end
    return true, nil
end

local OPTION_KEYS = {
    extract_images = true,
    page_markers = true,
}

local function reject_unknown(options: { [string]: any }, allowed: { [string]: boolean }): string?
    for key in pairs(options) do
        if allowed[key] ~= true then
            return "unknown option: " .. tostring(key)
        end
    end

    return nil
end

local function normalize_options(options: ConvertOptions?): (Settings?, string?)
    if options == nil then
        return { extract_images = false, page_markers = false }, nil
    end

    if type(options) ~= "table" then
        return nil, "options must be a table when provided"
    end

    local unknown = reject_unknown(options, OPTION_KEYS)
    if unknown ~= nil then
        return nil, unknown
    end

    for _, key in ipairs({ "extract_images", "page_markers" }) do
        if options[key] ~= nil and type(options[key]) ~= "boolean" then
            return nil, key .. " must be a boolean when provided"
        end
    end

    return { extract_images = options.extract_images == true, page_markers = options.page_markers == true }, nil
end

local SLIDE_CLOSE = " -->"

-- slide_marker splits a `<!-- slide N<rest> -->` line into N and rest without
-- lazy quantifiers, so the cost is linear in the line length.
local function slide_marker(line: string): (string?, string?)
    local number, after = line:match("^<!%-%- slide (%d+)()")
    if number == nil or after == nil then
        return nil, nil
    end
    local close = #line - #SLIDE_CLOSE + 1
    if close < after or line:sub(close) ~= SLIDE_CLOSE then
        return nil, nil
    end
    return number, line:sub(after, close - 1)
end

-- markers returns the hidden page and slide comments that convert inserts when
-- page_markers is set, in document order. A marker occupies its own line:
-- `<!-- page N -->` or `<!-- slide N -->` / `<!-- slide N: Name -->`.
-- start and finish are byte offsets of the comment, so a reader can assign each
-- piece of text to the last marker that precedes it.
local function markers(markdown: string): { Marker }
    local found: { Marker } = {}
    local position = 1
    local length = #markdown
    while position <= length do
        local line_end = markdown:find("\n", position, true) or (length + 1)
        local line = markdown:sub(position, line_end - 1)
        local page = line:match("^<!%-%- page (%d+) %-%->$")
        if page ~= nil then
            found[#found + 1] = { kind = "page", number = math.tointeger(tonumber(page)) :: integer, start = position, finish = line_end - 1 }
        else
            local slide, rest = slide_marker(line)
            if slide ~= nil then
                local name: string? = nil
                if type(rest) == "string" then
                    name = rest:match("^: (.+)$")
                end
                found[#found + 1] = { kind = "slide", number = math.tointeger(tonumber(slide)) :: integer, name = name, start = position, finish = line_end - 1 }
            end
        end
        position = line_end + 1
    end
    return found
end

-- strip_markers removes marker lines so text can be embedded or displayed
-- without them.
local function strip_markers(text: string): string
    local kept = {}
    local position = 1
    local length = #text
    while position <= length + 1 do
        local line_end = text:find("\n", position, true) or (length + 1)
        local line = text:sub(position, line_end - 1)
        if not (line:match("^<!%-%- page %d+ %-%->$") or slide_marker(line) ~= nil) then
            kept[#kept + 1] = line
        end
        position = line_end + 1
    end
    return table.concat(kept, "\n")
end

local function normalize_images(images: any): (any, error?)
    if images == nil then
        return {}, nil
    end

    if type(images) ~= "table" then
        return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = PREFIX .. "converter returned invalid images: expected table, got " .. type(images), details = {code = "internal"}}) :: error)
    end

    local out = {}
    for index, image in ipairs(images) do
        if type(image) ~= "table" then
            return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = PREFIX .. "converter returned invalid image: expected table, got " .. type(image), details = {code = "internal"}}) :: error)
        end
        if type(image.name) ~= "string" then
            return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = PREFIX .. "converter returned invalid image name: expected string, got " .. type(image.name), details = {code = "internal"}}) :: error)
        end
        if type(image.data) ~= "string" then
            return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = PREFIX .. "converter returned invalid image data: expected binary string, got " .. type(image.data), details = {code = "internal"}}) :: error)
        end
        out[index] = {
            page = image.page,
            name = image.name,
            data = image.data,
        }
    end

    return out, nil
end

local function new(runtime: Runtime?): any
    local deps = runtime or {}
    local funcs = deps.funcs or require("funcs")
    local http_client = deps.http_client or require("http_client")

    local function download(url: string): (string?, string?)
        local resp, err = http_client.get(url, {
            timeout = DOWNLOAD_TIMEOUT,
            max_response_body = MAX_INPUT_BYTES,
        })
        if err ~= nil then
            return nil, "download failed: " .. tostring(err)
        end

        if resp == nil then
            return nil, "download failed: empty response"
        end

        local status = resp.status_code or 0
        if status < 200 or status >= 300 then
            return nil, "download failed: HTTP " .. tostring(status)
        end

        local final_url = resp.url
        if type(final_url) == "string" then
            local ok, reason = is_public_url(final_url)
            if not ok then
                return nil, "download failed: redirected to a disallowed url: " .. tostring(reason)
            end
        end

        local body = resp.body
        if type(body) ~= "string" or #body == 0 then
            return nil, "download failed: empty body"
        end

        if #body > MAX_INPUT_BYTES then
            return nil, "download failed: response exceeds " .. tostring(MAX_INPUT_BYTES) .. " bytes"
        end

        return body, nil
    end

    local function resolve_source(request: ConvertRequest): (string?, error?)
        if type(request) ~= "table" then
            return nil, (errors.new({kind = errors.INVALID, retryable = false,
                message = PREFIX .. "request must be a table", details = {code = "invalid_input"}}) :: error)
        end

        local has_bytes = request.bytes ~= nil
        local has_url = request.url ~= nil
        if has_bytes == has_url then
            return nil, (errors.new({kind = errors.INVALID, retryable = false,
                message = PREFIX .. "request must set exactly one source: bytes or url", details = {code = "invalid_input"}}) :: error)
        end

        local blob: string
        if has_url then
            if type(request.url) ~= "string" or #request.url == 0 then
                return nil, (errors.new({kind = errors.INVALID, retryable = false,
                message = PREFIX .. "url must be a non-empty string", details = {code = "invalid_input"}}) :: error)
            end
            local url_ok, url_reason = is_public_url(request.url)
            if not url_ok then
                return nil, (errors.new({kind = errors.INVALID, retryable = false,
                message = PREFIX .. tostring(url_reason), details = {code = "invalid_input"}}) :: error)
            end

            local body, derr = download(request.url)
            if derr ~= nil then
                return nil, (errors.new({kind = errors.UNAVAILABLE, retryable = true,
                message = PREFIX .. derr, details = {code = "download_failed"}}) :: error)
            end
            blob = body :: string
        else
            if type(request.bytes) ~= "string" or #request.bytes == 0 then
                return nil, (errors.new({kind = errors.INVALID, retryable = false,
                message = PREFIX .. "bytes must be a non-empty binary string", details = {code = "invalid_input"}}) :: error)
            end
            blob = request.bytes :: string
        end

        if #blob > MAX_INPUT_BYTES then
            return nil, (errors.new({kind = errors.INVALID, retryable = false,
                message = PREFIX .. "input exceeds " .. tostring(MAX_INPUT_BYTES) .. " bytes", details = {code = "invalid_input"}}) :: error)
        end

        return blob, nil
    end

    local function convert(request: ConvertRequest, options: ConvertOptions?): (any, error?)
        local blob, src_err = resolve_source(request)
        if src_err ~= nil then
            return nil, src_err
        end

        local settings, opt_err = normalize_options(options)
        if opt_err ~= nil or settings == nil then
            return nil, (errors.new({kind = errors.INVALID, retryable = false,
                message = PREFIX .. tostring(opt_err), details = {code = "invalid_input"}}) :: error)
        end

        local wasm_request = {
            bytes = blob,
            options = {
                ["extract-images"] = settings.extract_images,
                ["page-markers"] = settings.page_markers,
            },
        }

        local result, call_err = funcs.call(CONVERTER, wasm_request)
        if call_err ~= nil then
            return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = tostring(call_err), details = {code = "internal"}}) :: error)
        end

        if type(result) ~= "table" then
            return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = PREFIX .. "converter returned no result", details = {code = "internal"}}) :: error)
        end

        if result.err ~= nil then
            local message = (type(result.err) == "table" and tostring(result.err.message)) or tostring(result.err)
            return nil, (errors.new({kind = errors.INVALID, retryable = false,
                message = message, details = {code = "decode_failed"}}) :: error)
        end

        local document = result.ok
        if type(document) ~= "table" then
            return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = PREFIX .. "converter returned invalid document: expected table, got " .. type(document), details = {code = "internal"}}) :: error)
        end
        if type(document.markdown) ~= "string" then
            return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = PREFIX .. "converter returned invalid markdown: expected string, got " .. type(document.markdown), details = {code = "internal"}}) :: error)
        end

        local images, images_err = normalize_images(document.images)
        if images_err ~= nil then
            return nil, images_err
        end

        return {
            markdown = document.markdown,
            images = images,
        }, nil
    end

    -- page_resources returns one entry per page: { page, text_len, image_count }.
    -- A page with little text and one or more images is a scanned page, so callers
    -- can render and OCR only those pages instead of the whole document.
    local function page_resources(request: ConvertRequest): (any, error?)
        local blob, src_err = resolve_source(request)
        if src_err ~= nil then
            return nil, src_err
        end

        local result, call_err = funcs.call(PAGE_RESOURCES, blob)
        if call_err ~= nil then
            return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = tostring(call_err), details = {code = "internal"}}) :: error)
        end
        if type(result) ~= "table" then
            return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = PREFIX .. "page_resources returned no result", details = {code = "internal"}}) :: error)
        end
        if result.err ~= nil then
            local message = (type(result.err) == "table" and tostring(result.err.message)) or tostring(result.err)
            return nil, (errors.new({kind = errors.INVALID, retryable = false,
                message = message, details = {code = "decode_failed"}}) :: error)
        end

        local raw = result.ok
        if type(raw) ~= "table" then
            return nil, (errors.new({kind = errors.INTERNAL, retryable = true,
                message = PREFIX .. "page_resources returned invalid pages: expected table, got " .. type(raw), details = {code = "internal"}}) :: error)
        end

        local pages = {}
        for _, p in ipairs(raw :: { any }) do
            pages[#pages + 1] = {
                page = p.page,
                text_len = p["text-len"],
                image_count = p["image-count"],
            }
        end
        return pages, nil
    end

    return { convert = convert, page_resources = page_resources }
end

local default = new()

return {
    convert = default.convert,
    page_resources = default.page_resources,
    markers = markers,
    strip_markers = strip_markers,
    new = new,
    limits = { max_input_bytes = MAX_INPUT_BYTES },
}
