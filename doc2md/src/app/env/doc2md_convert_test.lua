local test = require("test")
local doc2md = require("doc2md")
local fixtures = require("fixtures")
local pdf_pages = require("pdf_pages")
local registry = require("registry")

local function assert_markdown_document(document, expected)
    test.eq(type(document), "table")
    test.eq(type(document.markdown), "string")
    test.contains(document.markdown, expected)
    test.eq(type(document.images), "table")
end

local function convert(bytes, extract_images)
    return doc2md.convert({ bytes = bytes }, { extract_images = extract_images })
end

local function expect_error(value: any, err: any?): any
    test.is_nil(value)
    if err == nil then
        error("expected an error")
    end
    return err
end

local function fake(call_impl)
    return doc2md.new({
        funcs = { call = call_impl },
        http_client = { get = function() return nil, "http_client must not be used in this test" end },
    })
end

local function define()
    test.describe("doc2md.convert", function()
        test.it("drops NUL glyphs consistently across PDF decoders and text runs", function()
            local font = "/Subtype /Type1 /BaseFont /Helvetica"
            local cmap = "1 begincodespacerange <00> <FF> endcodespacerange 2 beginbfchar <41> <0000> <42> <0042> endbfchar"
            local cases = {
                {font, "(A) Tj", cmap, ""},
                {font, "(BAB) Tj", cmap, "BB"},
                {font, "(B) Tj (A) Tj (B) Tj", cmap, "BB"},
                {font, "(C) Tj", cmap, "C"},
                {font, "<0100> Tj", "1 begincodespacerange <0000> <FFFF> endcodespacerange 2 beginbfchar <0001> <0041> <0100> <0000> endbfchar", ""},
                {font .. " /Encoding << /BaseEncoding /WinAnsiEncoding /Differences [65 /uni0000] >>", "(A) Tj", nil, ""},
                {font .. " /Encoding << /BaseEncoding /WinAnsiEncoding /Differences [65 /u0000] >>", "(BAB) Tj", nil, "BB"},
                {font, "<48656C6C6F0020776F726C64> Tj", nil, "Helloworld"},
            }
            for _, case in ipairs(cases) do
                local document, err = doc2md.convert({bytes = pdf_pages.text_page(case[1], case[2], case[3])})
                test.is_nil(err)
                test.is_nil((document.markdown:find(string.char(0), 1, true)))
                test.eq((document.markdown:gsub("%s", "")), case[4])
            end
        end)

        test.it("leaves the effective conversion budget to the caller", function()
            local converter = assert(registry.get("kickside.convert.doc2md:converter"))
            local data = converter.data or converter
            test.eq(data.options.limits.max_execution_ms, 600000)
            local page_resources = assert(registry.get("kickside.convert.doc2md:page_resources"))
            local page_data = page_resources.data or page_resources
            test.eq(page_data.options.limits.max_execution_ms, 15000)
        end)
        test.it("keeps page markers separate after a trailing bullet and an empty page", function()
            local bytes = pdf_pages.pdf({0, 0, 0}, nil, nil, {string.char(149), "Next page fact"})
            for _, images in ipairs({false, true}) do
                local document, err = doc2md.convert({bytes = bytes}, {extract_images = images, page_markers = true})
                test.is_nil(err)
                test.eq(document.markdown, "<!-- page 1 -->\n\n<!-- page 2 -->\n\nNext page fact\n\n<!-- page 3 -->\n\n")
                local markers = doc2md.markers(document.markdown)
                test.eq(#markers, 3)
                for page, marker in ipairs(markers) do test.eq(marker.number, page) end
            end
        end)
        test.it("returns PDF image page identity in page order, including shared resources and incomplete coverage", function()
            for _, counts in ipairs({ {1,1,1,1,1,1,1,1,1,1,1,1}, {2,0,1,1} }) do
                local document, err = doc2md.convert({bytes = pdf_pages.pdf(counts)}, {extract_images = true, page_markers = true})
                test.is_nil(err)
                local index = 0
                for page, count in ipairs(counts) do
                    for _ = 1, count do
                        index = index + 1
                        test.eq(document.images[index].page, page)
                    end
                end
                test.eq(#document.images, index)
                test.eq(#doc2md.markers(document.markdown), #counts)
            end
        end)
        test.it("encodes PDF image samples in any supported color space as PNG and omits undecodable ones", function()
            local bytes = pdf_pages.image_pages({
                { attributes = "/Width 2 /Height 1 /BitsPerComponent 8 /ColorSpace [/Separation /Black /DeviceRGB {1}]", data = string.char(0, 255),
                  objects = {{ attributes = "/FunctionType 0 /Domain [0 1] /Range [0 1 0 1 0 1] /Size [2] /BitsPerSample 8", body = string.char(255, 255, 255, 0, 0, 0) }} },
                { attributes = "/Width 2 /Height 1 /BitsPerComponent 8 /ColorSpace [/DeviceN [/Cyan /Magenta] /DeviceCMYK {1}]", data = string.char(255, 0, 0, 255),
                  objects = {{ attributes = "/FunctionType 4 /Domain [0 1 0 1] /Range [0 1 0 1 0 1 0 1]", body = "{ 0 0 }" }} },
                { attributes = "/Width 2 /Height 1 /BitsPerComponent 8 /ColorSpace [/Indexed /DeviceRGB 1 <FF00000000FF>]", data = string.char(0, 1) },
                { attributes = "/Width 8 /Height 1 /ImageMask true", data = string.char(170) },
                { attributes = "/Width 8 /Height 8 /BitsPerComponent 1 /ColorSpace /DeviceGray /Filter /CCITTFaxDecode", data = string.char(38, 160, 0, 16) },
            })
            local document, err = doc2md.convert({bytes = bytes}, {extract_images = true})
            test.is_nil(err)
            test.eq(#document.images, 4)
            for index, image in ipairs(document.images) do
                test.eq(image.page, index)
                test.eq(image.name:sub(-4), ".png")
                test.eq(image.data:sub(1, 8), "\137PNG\r\n\26\n")
            end
        end)
        test.it("counts an undecodable scanned page so uploads can render it", function()
            local bytes = pdf_pages.image_pages({
                { attributes = "/Width 8 /Height 8 /BitsPerComponent 1 /ColorSpace /DeviceGray /Filter /CCITTFaxDecode /DecodeParms << /K -1 /Columns 8 /Rows 8 >>", data = string.char(38, 162, 255, 254, 0, 32, 2) },
            })
            local document, err = doc2md.convert({bytes = bytes}, {extract_images = true, page_markers = true})
            test.is_nil(err)
            test.eq(#document.images, 0)
            local pages, scan_err = doc2md.page_resources({bytes = bytes})
            test.is_nil(scan_err)
            test.eq(#pages, 1)
            test.eq(pages[1].page, 1)
            test.eq(pages[1].image_count, 1)
            test.eq(pages[1].text_len, 0)
        end)
        test.it("omits indirect undecodable filters and non-painting colorants while counting their pages", function()
            local bytes = pdf_pages.image_pages({
                { attributes = "/Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Filter {1}", data = string.char(128), objects = {{attributes = "/CCITTFaxDecode"}} },
                { attributes = "/Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Filter [{1}]", data = string.char(128), objects = {{attributes = "/CCITTFaxDecode"}} },
                { attributes = "/Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace [/Separation /None /DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >>]", data = string.char(128) },
            })
            local document, err = doc2md.convert({bytes = bytes}, {extract_images = true, page_markers = true})
            test.is_nil(err)
            test.eq(#document.images, 0)
            local pages, scan_err = doc2md.page_resources({bytes = bytes})
            test.is_nil(scan_err)
            test.eq(#pages, 3)
            for index, page in ipairs(pages) do
                test.eq(page.page, index)
                test.eq(page.image_count, 1)
                test.eq(page.text_len, 0)
            end
        end)
        test.it("converts sampled functions with 32 singleton dimensions", function()
            local names = {}
            for index = 1, 32 do names[index] = "/Ink" .. index end
            local bytes = pdf_pages.image_pages({
                { attributes = "/Width 2 /Height 1 /BitsPerComponent 8 /ColorSpace [/DeviceN [" .. table.concat(names, " ") .. "] /DeviceGray {1}]", data = string.rep(string.char(0), 32) .. string.rep(string.char(255), 32),
                  objects = {{attributes = "/FunctionType 0 /Domain [" .. string.rep("0 1 ", 32) .. "] /Range [0 1] /Size [" .. string.rep("1 ", 32) .. "] /BitsPerSample 8", body = string.char(73)}} },
            })
            local document, err = doc2md.convert({bytes = bytes}, {extract_images = true})
            test.is_nil(err)
            test.eq(#document.images, 1)
            test.eq(document.images[1].data:sub(1, 8), "\137PNG\r\n\26\n")
        end)
        test.it("counts every image placement and Form before size filtering", function()
            for _, form in ipairs({false, true}) do
                local pages, err = doc2md.page_resources({bytes = pdf_pages.pdf({2,1}, form)})
                test.is_nil(err)
                test.eq(pages[1].image_count, form and 4 or 2)
                test.eq(pages[2].image_count, form and 3 or 1)
            end
        end)
        test.it("counts inline images even without direct image resources", function()
            local pages, err = doc2md.page_resources({bytes = pdf_pages.pdf({1,0}, false, true)})
            test.is_nil(err)
            test.eq(pages[1].image_count, 2)
            test.eq(pages[2].image_count, 1)
        end)
        test.it("preserves optional page identity through the Lua normalizer", function()
            local document, err = fake(function()
                return {ok = {markdown = "", images = {{name = "scan.png", data = "bytes", page = 12}, {name = "figure.png", data = "bytes"}}}}, nil
            end).convert({bytes = "data"})
            test.is_nil(err)
            test.eq(document.images[1].page, 12)
            test.is_nil(document.images[2].page)
        end)

        test.it("stringifies structured conversion and page-resource error messages", function()
            local mod = fake(function() return { err = { message = 409 } }, nil end)
            for _, operation in ipairs({ mod.convert, mod.page_resources }) do
                local value, err = operation({ bytes = fixtures.pdf })
                test.is_nil(value)
                test.not_nil(err)
                test.eq(err:details().code, "decode_failed")
                test.eq(err:message(), "409")
            end
        end)
        test.it("converts a PDF blob to markdown without images by default", function()
            local document, err = doc2md.convert({ bytes = fixtures.pdf })
            test.is_nil(err)
            assert_markdown_document(document, "Hello from PDF")
            test.eq(#document.images, 0)
        end)

        test.it("converts DOCX and only returns images when requested", function()
            local plain, plain_err = convert(fixtures.docx, false)
            test.is_nil(plain_err)
            assert_markdown_document(plain, "Hello from DOCX")
            test.contains(plain.markdown, "Second paragraph")
            test.eq(#plain.images, 0)

            local with_images, image_err = convert(fixtures.docx, true)
            test.is_nil(image_err)
            assert_markdown_document(with_images, "Hello from DOCX")
            test.eq(#with_images.images, 1)
            test.eq(type(with_images.images[1].name), "string")
            test.contains(with_images.images[1].name, ".")
            test.eq(type(with_images.images[1].data), "string")
            test.eq(#with_images.images[1].data > 0, true)
        end)

        test.it("marks PDF pages and PPTX slides with hidden comments when asked", function()
            local pdf, pdf_err = doc2md.convert({ bytes = fixtures.pdf }, { page_markers = true })
            test.is_nil(pdf_err)
            test.contains(pdf.markdown, "<!-- page 1 -->")
            local pptx, pptx_err = doc2md.convert({ bytes = fixtures.pptx }, { page_markers = true })
            test.is_nil(pptx_err)
            test.contains(pptx.markdown, "<!-- slide 1")
            local plain, plain_err = doc2md.convert({ bytes = fixtures.pdf })
            test.is_nil(plain_err)
            test.is_nil((plain.markdown:find("<!-- page", 1, true)))
        end)

        test.it("passes page_markers to the component", function()
            local seen
            local mod = fake(function(_, request) seen = request.options; return { ok = { markdown = "", images = {} } }, nil end)
            local _, err = mod.convert({ bytes = fixtures.pdf }, { page_markers = true, extract_images = true })
            test.is_nil(err)
            test.eq(seen["page-markers"], true)
            test.eq(seen["extract-images"], true)
            local _, default_err = mod.convert({ bytes = fixtures.pdf })
            test.is_nil(default_err)
            test.eq(seen["page-markers"], false)
        end)

        test.it("rejects a non-boolean page_markers option", function()
            local err = expect_error(doc2md.convert({ bytes = fixtures.pdf }, { page_markers = "yes" }))
            test.eq(err:details().code, "invalid_input")
        end)

        test.it("locates page and slide markers and strips them from text", function()
            local markdown = "<!-- page 1 -->\n\nIntro\n\n<!-- page 2 -->\n\nTerms\n<!-- slide 3: Pricing -->\nPlans"
            local found = doc2md.markers(markdown)
            test.eq(#found, 3)
            test.eq(found[1].kind, "page");test.eq(found[1].number, 1);test.eq(found[1].start, 1)
            test.eq(found[2].kind, "page");test.eq(found[2].number, 2);test.eq(markdown:sub(found[2].start, found[2].finish), "<!-- page 2 -->")
            test.eq(found[3].kind, "slide");test.eq(found[3].number, 3);test.eq(found[3].name, "Pricing")
            test.is_nil(found[1].name)
            local stripped = doc2md.strip_markers(markdown)
            test.is_nil((stripped:find("<!--", 1, true)))
            test.contains(stripped, "Intro");test.contains(stripped, "Terms");test.contains(stripped, "Plans")
            test.eq(#doc2md.markers("no markers here"), 0)
            test.eq(#doc2md.markers("inline <!-- page 4 --> is not a marker line"), 0)
        end)

        test.it("strips markers around lines longer than the pattern backtrack budget", function()
            local long_line = string.rep("lorem ipsum dolor sit amet ", 9000)
            local body = "short line\n" .. long_line .. "\nlast line\n"
            local markdown = "<!-- page 1 -->\n" .. body .. "<!-- slide 2: Plans -->\n" .. body .. "<!-- page 3 -->\n" .. body .. "tail"
            test.eq(#long_line > 200000, true)
            test.eq(doc2md.strip_markers(markdown), body .. body .. body .. "tail")
            local found = doc2md.markers(markdown)
            test.eq(#found, 3)
            test.eq(found[2].name, "Plans")
        end)

        test.it("strips edge-case inputs", function()
            test.eq(doc2md.strip_markers(""), "")
            test.eq(doc2md.strip_markers("a\n<!-- slide 1 -->\nb\n"), "a\nb\n")
            test.eq(doc2md.strip_markers("<!-- slide 1-->\n<!-- slide x -->"), "<!-- slide 1-->\n<!-- slide x -->")
        end)

        test.it("converts XLSX to a markdown table", function()
            local document, err = convert(fixtures.xlsx, false)
            test.is_nil(err)
            assert_markdown_document(document, "Hello from XLSX")
            test.eq(#document.images, 0)
        end)

        test.it("converts PPTX to markdown", function()
            local document, err = convert(fixtures.pptx, false)
            test.is_nil(err)
            assert_markdown_document(document, "Hello from PPTX")
            test.eq(#document.images, 0)
        end)

        test.it("converts legacy DOC and honors image extraction", function()
            local plain, plain_err = convert(fixtures.doc, false)
            test.is_nil(plain_err)
            assert_markdown_document(plain, "Hello from DOC legacy")
            test.contains(plain.markdown, "Second paragraph here")
            test.eq(#plain.images, 0)

            local with_images, image_err = convert(fixtures.doc, true)
            test.is_nil(image_err)
            assert_markdown_document(with_images, "Hello from DOC legacy")
            test.eq(#with_images.images >= 1, true)
            test.eq(type(with_images.images[1].data), "string")
            test.contains(with_images.images[1].name, ".")
            test.eq(#with_images.images[1].data > 0, true)
        end)

        test.it("converts legacy XLS to a markdown table", function()
            local document, err = convert(fixtures.xls, false)
            test.is_nil(err)
            assert_markdown_document(document, "Hello from XLS")
            test.contains(document.markdown, "42")
            test.eq(#document.images, 0)
        end)

        test.it("converts legacy PPT and honors image extraction", function()
            local plain, plain_err = convert(fixtures.ppt, false)
            test.is_nil(plain_err)
            assert_markdown_document(plain, "Hello from PPT legacy")
            test.eq(#plain.images, 0)

            local with_images, image_err = convert(fixtures.ppt, true)
            test.is_nil(image_err)
            assert_markdown_document(with_images, "Hello from PPT legacy")
            test.eq(#with_images.images >= 1, true)
            test.eq(type(with_images.images[1].data), "string")
        end)

        test.it("converts RTF and honors image extraction without leaking hex image data", function()
            local plain, plain_err = convert(fixtures.rtf, false)
            test.is_nil(plain_err)
            assert_markdown_document(plain, "Hello from RTF legacy")
            test.contains(plain.markdown, "Second line of rtf")
            test.eq(#plain.images, 0)
            test.eq(plain.markdown:find("89504e47", 1, true), nil)

            local with_images, image_err = convert(fixtures.rtf, true)
            test.is_nil(image_err)
            assert_markdown_document(with_images, "Hello from RTF legacy")
            test.eq(#with_images.images >= 1, true)
            test.eq(type(with_images.images[1].data), "string")
        end)

        test.it("converts plain-text bytes as a text document", function()
            local document, err = doc2md.convert({ bytes = fixtures.garbage })
            test.is_nil(err)
            assert_markdown_document(document, "plain text bytes")
            test.eq(#document.images, 0)
        end)

        test.it("rejects genuinely unsupported binary with a decode error", function()
            local binary = string.rep(string.char(0x00, 0xFF, 0x13, 0x37, 0x80, 0x01), 16)
            local err = expect_error(doc2md.convert({ bytes = binary }))
            test.eq(err:details().code, "decode_failed")
            test.contains(tostring(err), "unsupported")
        end)

        test.it("rejects a non-table request", function()
            local err = expect_error(doc2md.convert(""))
            test.eq(err:details().code, "invalid_input")
            test.contains(tostring(err), "request must be a table")
        end)

        test.it("rejects a request with neither source", function()
            local err = expect_error(doc2md.convert({}))
            test.eq(err:details().code, "invalid_input")
            test.contains(tostring(err), "exactly one source")
        end)

        test.it("rejects a request with both sources", function()
            local err = expect_error(doc2md.convert({ bytes = fixtures.pdf, url = "https://example.com/x.pdf" }))
            test.eq(err:details().code, "invalid_input")
            test.contains(tostring(err), "exactly one source")
        end)

        test.it("rejects empty bytes", function()
            local err = expect_error(doc2md.convert({ bytes = "" }))
            test.eq(err:details().code, "invalid_input")
            test.contains(tostring(err), "non-empty")
        end)

        test.it("rejects non-public download URLs", function()
            for _, url in ipairs({
                "http://127.0.0.1/doc.pdf",
                "http://169.254.169.254/latest/meta-data/",
                "http://10.0.0.1/a.pdf",
                "http://100.64.0.1/a.pdf",
                "http://[::1]/a.pdf",
                "http://[::ffff:169.254.169.254]/a.pdf",
                "http://user:pass@example.com/a.pdf",
                "http://0177.0.0.1/a.pdf",
                "http://012.0.0.1/a.pdf",
                "http://0xa9.0xfe.0xa9.0xfe/latest/meta-data/",
                "http://169.254.43518/a.pdf",
                "http://127.1/a.pdf",
                "http://10.1/a.pdf",
                "http://0x7f.1/a.pdf",
                "http://2852039166/a.pdf",
                "http://metadata.goog/a.pdf",
                "http://metadata.google.internal./a.pdf",
                "http://100.100.100.200/latest/meta-data/",
                "http://sub.localhost/a.pdf",
            }) do
                local err = expect_error(doc2md.convert({ url = url }))
                test.eq(err:details().code, "invalid_input")
                test.contains(tostring(err), "not allowed")
            end
        end)

        test.it("rejects a non-boolean extract_images option", function()
            local err = expect_error(doc2md.convert({ bytes = fixtures.pdf }, { extract_images = "yes" }))
            test.eq(err:details().code, "invalid_input")
            test.contains(tostring(err), "extract_images")
        end)

        test.it("rejects an unknown option", function()
            local err = expect_error(doc2md.convert({ bytes = fixtures.pdf }, { extract = true }))
            test.eq(err:details().code, "invalid_input")
            test.contains(tostring(err), "unknown option: extract")
        end)

        test.it("rejects a non-http url scheme", function()
            local err = expect_error(doc2md.convert({ url = "ftp://example.com/x.pdf" }))
            test.eq(err:details().code, "invalid_input")
            test.contains(tostring(err), "http(s) URL")
        end)

        test.it("rejects an oversized bytes source", function()
            local oversized = string.rep("A", (128 * 1024 * 1024) + 1)
            local err = expect_error(doc2md.convert({ bytes = oversized }))
            test.eq(err:details().code, "invalid_input")
            test.contains(tostring(err), "exceeds")
        end)

        test.it("surfaces an internal error when the component returns no result", function()
            local err = expect_error(fake(function() return nil, nil end).convert({ bytes = fixtures.pdf }))
            test.eq(err:details().code, "internal")
            test.contains(tostring(err), "no result")
        end)

        test.it("surfaces an internal error when funcs.call fails", function()
            local err = expect_error(fake(function() return nil, "host exploded" end).convert({ bytes = fixtures.pdf }))
            test.eq(err:details().code, "internal")
            test.contains(tostring(err), "host exploded")
        end)

        test.it("passes through a component decode error", function()
            local err = expect_error(fake(function() return { err = { message = "unsupported format" } }, nil end).convert({ bytes = fixtures.pdf }))
            test.eq(err:details().code, "decode_failed")
            test.contains(tostring(err), "unsupported format")
        end)

        test.it("rejects an invalid document shape from the component", function()
            local err = expect_error(fake(function() return { ok = "not a table" }, nil end).convert({ bytes = fixtures.pdf }))
            test.eq(err:details().code, "internal")
            test.contains(tostring(err), "invalid document")
        end)

        test.it("rejects an invalid images shape from the component", function()
            local err = expect_error(fake(function()
                return { ok = { markdown = "ok", images = { { name = "x.png", data = 42 } } } }, nil
            end).convert({ bytes = fixtures.pdf }))
            test.eq(err:details().code, "internal")
            test.contains(tostring(err), "invalid image data")
        end)

        test.it("exposes a tostring-able native error", function()
            local err = expect_error(doc2md.convert({}))
            test.eq(type(err), "userdata")
            test.eq(type(err:message()), "string")
            test.eq(type(err:details().code), "string")
            test.eq(("got: " .. err):find("doc2md:") ~= nil, true)
        end)

        test.it("exposes max_input_bytes through limits", function()
            test.eq(type(doc2md.limits), "table")
            test.eq(type(doc2md.limits.max_input_bytes), "number")
            test.eq(doc2md.limits.max_input_bytes > 0, true)
        end)
    end)
end

local run_cases = test.run_cases(define)

local function run(options)
    return run_cases(options)
end

return { run = run }
