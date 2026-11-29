-- Exercise the real shelf controller, pagination and fallback without a KOReader screen.
local plugin = {}
local rows, events = {}, {}
for id = 1, 300 do rows[id] = {bookId=tostring(id), title="Book "..id} end
local function nothing() end
local widget = {}
function widget:extend(class) return setmetatable(class, {__index=self}) end
function widget:new(opts) return setmetatable(opts, {__index=self}) end
local layout = {resetLayout=nothing, clear=nothing, copy=function() return {} end}
local menu = widget:extend{item_dimen=layout, page_info=layout, return_button=layout,
    content_group=layout, updatePageInfo=nothing, mergeTitleBarIntoLayout=nothing}
function menu:_recalculateDimen() self.perpage = self.items_per_page end
local screen = {setDirty=nothing, scheduleIn=nothing, close=nothing}
function screen:show(view)
    self.shown=view
    if view.buttons then return end
    view.page, view.item_group = 1, widget:new{clear=nothing}
    view:updateItems()
end
local ui_modules = {
    ["ui/widget/menu"]=menu, ["ui/uimanager"]=screen, ["device"]={screen={}},
    ["miuread.shelf_progress"]={is_finished=function() return false end},
}
local function ui_require(name) return ui_modules[name] or widget end
local shelf = setfenv(assert(loadfile("miuread.koplugin/miuread/shelf_view.lua")),
    setmetatable({require=ui_require}, {__index=_G}))()

local input = assert(io.open("miuread.koplugin/main.lua", "rb"))
local main = input:read("*a")
input:close()
local env = setmetatable({Plugin=plugin, ShelfView=shelf, logger={warn=nothing},
    SHELF_CACHE_TTL=900, SHELF_DIRECT_CACHE_TTL=21600}, {__index=_G})
local function load_method(name)
    local first = assert(main:find("function Plugin:"..name.."(",1,true))
    local last = assert(main:find("\nend\n", first, true))
    setfenv(assert(loadstring(main:sub(first,last+3))), env)()
end
load_method("load_shelf")
load_method("show_shelf")
load_method("show_shelf_search_dialog")
load_method("_update_open_shelf_download_status")
local test = setmetatable({
    store={preferences=function() return {} end, library=function() return {} end, get=function() return {} end},
    library={
        cached=function() return rows, {}, os.time() end,
        local_books=function() error("Unexpected local file scan on cached or forced load") end,
        sort_filter=function(_,books) return books end,
    },
    logged_in=function() return true end, _save_shelf_context=nothing,
    _shelf_tabs=function() return {{id="books",label="Books"}} end,
    _shelf_rows=function(_,_,_,books) return books end,
    _shelf_covers_enabled=function() return false end,
    _clear_cover_guard=nothing,
    _shelf_status_text=function(_,book) return book.download_status or book.status_text end,
}, {__index=plugin})
function test:_prepare_shelf_rows(books)
    for _,book in ipairs(books) do
        events[#events+1]=book.bookId
        book.status_text="offline "..book.bookId
        book.cover_path="cover/"..book.bookId
    end
end

test:show_shelf(false,false,"account")
local view = assert(test._shelf_view)
assert(#events==8 and events[8]=="8", "Only first-page books should resolve file state")
assert(view.item_table[3].status=="offline 1" and view.item_table[3].cover_path=="cover/1")
view:updateItems(nil,true)
assert(#events==8, "Cover redraw should not repeat file probes")
view.page=2
view:updateItems()
assert(#events==18 and events[9]=="9" and events[18]=="18")
test:_update_open_shelf_download_status("250","paused")
assert(#events==19 and view.item_table[252].status=="paused")
view.page=26
view:updateItems()
assert(view.item_table[252].status=="paused", "Opening a later page must preserve a new download status")
view.page=1
view:updateItems()
assert(view.item_table[3].status=="offline 1")

-- Search can find books on unopened pages. Its own page has no action rows.
env.InputDialog=widget:extend{getInputText=function() return "Book 29" end, onShowKeyboard=nothing}
env.UIManager,env.U,env._=screen,{trim=function(q) return q end},function(label) return label end
function test.library:search(books,query)
    local matches={}
    for _,book in ipairs(books) do
        if book.title:find(query,1,true) then matches[#matches+1]=book end
    end
    return matches
end
events={}
test:show_shelf_search_dialog(false,rows,"account")
screen.shown.buttons[1][2].callback()
local search_view=screen.shown
assert(#events==8 and #search_view.item_table==11 and search_view.item_table[1].status=="offline 29")
search_view.page=2
search_view:updateItems()
assert(#events==11 and search_view.item_table[11].status=="offline 299")

local refreshed=false
function test:_refresh_shelf_async(cb) refreshed=true; cb({}, {}, "offline") end
test:load_shelf(function(books,_,err) assert(books==rows and err=="offline") end,true,"account")
assert(refreshed, "Forced refresh must still fetch and retain the cache on failure")
local scans=0
test.library.cached=function() return {}, {}, 0 end
test.library.local_books=function() scans=scans+1; return {rows[1]}, {} end
test.logged_in=function() return false end
test.toast=nothing
test:load_shelf(function(books,_,err) assert(#books==0 and err) end,false,"generated")
assert(scans==1, "An empty cloud cache must still check for generated offline books")

-- A stock menu without custom shelf widgets still needs complete download/reading status.
events={}
test.library.cached=function() return rows, {}, os.time() end
shelf.show=function() error("Widget unavailable") end
function test:list(_,items) assert(items[#items].post_text=="offline 300") end
test:show_shelf(false,false,"account")
assert(#events==300)
print("Shelf paging, search, cover redraw, off-screen status, cached/forced loads and fallback passed")

-- Home's automatic freshness check should not materialize the filtered shelf.
load_method("_home_refresh_remote")
local now=500000
env.os={time=function() return now end}
env.Config={LIGHTWEIGHT_HOME_REMOTE_TTL=1800}
env.HOME_SHELF_REFRESH_TTL,env.HOME_REMOTE_AUTO_RETRY=900,60
env.HomeView={is_shown=function() return false end}
local cache,reads,requests,lightweight,available=nil,0,0,false,true
local home=setmetatable({
    store={get=function(_,key,default)
        assert(key=="shelf_cache")
        reads=reads+1
        return cache or default
    end},
    library={cached=function() error("Freshness check materialized the shelf") end},
    shelf_async={available=function() return available end},
    _home_background_blocked=nothing, _active_reader_ui=nothing,
    _lightweight_enabled=function() return lightweight end, logged_in=function() return true end,
    _network_radio_hint=function() return true end, is_online=function() return true end, toast=nothing,
    _background_claim=function() return "token" end, _background_release=nothing,
    _refresh_shelf_async=function(_,cb,skip,opts)
        requests=requests+1
        assert(skip and opts.allow_full_fallback~=opts.skip_online_probe)
        cb({}, {})
        return true
    end,
}, {__index=plugin})
env.logger.info=nothing
cache={updated_at=tostring(now-899)}
assert(not home:_home_refresh_remote(false,false) and reads==1 and requests==0)
cache.updated_at=now-900
assert(home:_home_refresh_remote(false,false) and requests==1)
assert(not home:_home_refresh_remote(false,false) and requests==1, "Retry throttle must survive the change")
home._home_remote_auto_attempt_at=nil
lightweight=true
cache.updated_at=now-1799
assert(not home:_home_refresh_remote(false,false))
cache=nil
assert(home:_home_refresh_remote(false,false) and requests==2, "Uninitialized shelves must refresh")
local before_force=reads
cache={updated_at=now}
available=false
assert(not home:_home_refresh_remote(false,false) and reads==before_force)
assert(home:_home_refresh_remote(true,true) and reads==before_force and requests==3,
    "Manual refresh must skip timestamp lookup even for a fresh cache")
print("Home refresh checks one timestamp, preserves TTL/retry decisions and bypasses age on manual refresh")
