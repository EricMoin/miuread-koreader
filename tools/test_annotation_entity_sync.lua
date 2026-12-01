-- Exercise the same E-Ink lookup and reconciliation used by manual sync.
package.path = "./miuread.koplugin/?.lua;" .. package.path
package.loaded["logger"] = {info=function() end, warn=function() end}
package.loaded["libs/libkoreader-lfs"] = {}
package.loaded["miuread.json"] = {is_null=function() return false end}
package.loaded["ltn12"] = {}
package.loaded["socketutil"] = {}
package.loaded["util"] = {}

local U = require("miuread.util")
local source_prefix = "<body><p>🌕 Chapter beginning with "
local quote, raw_quote = "甲&乙", "甲&amp;乙"
local raw = source_prefix .. raw_quote .. " and the end of the chapter.</p></body>"
local first = U.utf8_len(source_prefix) + 1 -- the emoji occupies two UTF-16 units
local last = first + U.utf8_len(raw_quote)
local expected = first .. "-" .. last
local book = {book_id="fixture", version=17}
local record = {eink_content_mode="eink-offline", progress_source_book_version=17}
local function row(kind)
    return {local_id=kind, kind=kind, book_id="fixture", source_path="/fixture.epub",
        chapter_uid="40", chapter_idx=1, book_version=17, sync_state="local_only",
        selected_text=quote, note=kind=="thought" and "A note" or "", remote_id=""}
end

local cache = {}
U.read_file = function(path) return cache[path] end
U.atomic_write = function(path, data) cache[path] = data; return true end
package.loaded["miuread.download_database"] = {account_key=function() return "test" end}
package.loaded["miuread.epub_installer"] = {read_chapter_text_by_uid=function() return raw end}
local references = {{range=expected, texts={{abstract=quote}}}}
package.loaded["miuread.thought_database"] = {
    load_chapter=function() return references end,
}
local native = {book=function() return {format="epub", version=17} end}
function native:request(method, path, args)
    assert(method == "GET" and path == "/book/search")
    if args.keyword ~= quote then
        local pos = raw:find(args.keyword, 1, true)
        if not pos then return {totalCount=0, result={}} end
        local lead = raw:sub(1, pos-1)
        local start = U.utf8_len(lead) + (lead:find("🌕", 1, true) and 1 or 0)
        return {totalCount=1, result={{chapterUid=40, abstract=args.keyword,
            absStart=start, keywordStart=start, absEnd=start+U.utf8_len(args.keyword)}}}
    end
    -- A unique visible quote still gives no proof that its width equals
    -- the source span. The search fragment can extend past the selection.
    return {totalCount=1, result={{chapterUid=40, abstract=quote .. " and the end",
        absStart=first, keywordStart=first, absEnd=last+12}}}
end
package.loaded["miuread.eink_client"] = {new=function() return native end}
local can_fetch, fetched_chapter = true, raw
local store = {book_cache_path=function() return "/cache" end, book_dir=function() end}
local reader = {store=store, eink_comment_source=function()
    if can_fetch then return fetched_chapter, "html", 17, false end
    return nil
end}

local saved, states = {}, {}
package.loaded["miuread.local_annotation_database"] = {
    pending=function() return {row("highlight"), row("thought")} end,
    summary=function() return {} end,
    mark_state=function(_, _, id, state, fields) states[id] = {state, fields.last_stage} end,
    mark_synced=function(_, _, id, remote, range) saved[id] = {remote, range} end,
}
local api = {
    bookmark_list=function() return {data={
        {bookmarkId="shorter", type=1, chapterUid=40, range=first .. "-" .. (first+3)},
        {bookmarkId="mark", type=1, chapterUid=40, range=expected},
    }} end,
    review_list_mine=function()
        return {reviews={{reviewId="idea", type=1, chapterUid=40, range=expected, content="A note"}}}
    end,
}
local sync = require("miuread.annotation_sync"):new(api, reader, store)
-- Older MiuRead EPUBs predate the E-Ink download-mode field.
local legacy = {book_version=17}
local function check_selection(metadata, kind)
    cache = {}
    local located, _, err = sync:_locate_with_chapter_candidates(book, metadata, row(kind), {eink=native})
    assert(located, tostring(err))
    assert(located.range == expected, "expected encoded span " .. expected .. ", got " .. located.range)
    assert(located.mark_text == quote)
end
check_selection(record, "highlight")
-- A migrated book can have no cached reviews. A nearby, independently
-- confirmed search hit still calibrates the raw source offsets.
references = {}
check_selection(legacy, "thought")

cache = {}
local report = sync:sync_book(book, record, {})
assert(report.reconciled == 2 and report.synced == 2 and report.failed == 0)
assert(saved.highlight[1] == "mark" and saved.highlight[2] == expected)
assert(saved.thought[1] == "idea" and saved.thought[2] == expected)

cache, fetched_chapter = {}, raw:gsub("Chapter beginning", "Different edition")
assert(not sync:_locate_with_chapter_candidates(book, legacy, row("highlight"), {eink=native}),
    "a different chapter cannot establish the endpoints")
cache, can_fetch = {}, false
assert(not sync:_locate_with_chapter_candidates(book, record, row("highlight"), {eink=native}),
    "missing original markup must not yield a truncated range from search")

local function check_failed_sync(state, stage)
    cache, saved, states = {}, {}, {}
    local result = sync:sync_book(book, legacy, {})
    assert(result.failed == 2 and result.synced == 0 and not next(saved))
    for _,kind in ipairs({"highlight", "thought"}) do
        assert(states[kind][1] == state and states[kind][2] == stage,
            kind .. ": expected " .. state .. " during " .. stage)
    end
end
can_fetch = true
check_failed_sync("locate_failed", "locate") -- fetched chapter still differs
reader.eink_comment_source = function() error("network request failed: nil") end
check_failed_sync("local_only", "locate")
native.book = function() error("connection timed out") end
check_failed_sync("local_only", "chapter")
native.book = function() return {format="epub", version=18} end
check_failed_sync("metadata_failed", "chapter")
print("E-Ink entity selection and cloud annotation reconciliation passed")
