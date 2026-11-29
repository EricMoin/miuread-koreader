-- The parked home must preserve the authoritative read position and avoid reloading
-- KOReader history unless it needs that source to identify the recently read book.
local f=assert(io.open("miuread.koplugin/main.lua","rb"))
local source=f:read("*a")
f:close()
local history_reads, normalized_paths, rendered=0,0,nil
local history, recent={},{}
local function copy(value)
    if type(value)~="table" then return value end
    local result={}
    for k,v in pairs(value) do result[k]=copy(v) end
    return result
end
local plugin={
    _home_recent_local_rows=function()
        history_reads=history_reads+1
        return history
    end,
    _recent_authoritative_state=function() return {current=recent} end,
    _home_prepare_hero_book=function(_,book) return book end,
    _home_update_lockscreen_session=function() end,
    _home_book_time=function(_,book) return book.read_at end,
}
local env=setmetatable({
    Plugin=plugin, U={copy=copy}, normalized_home_time=function(v) return tonumber(v) or 0 end,
    LocalLibrary={normalize=function(path) normalized_paths=normalized_paths+1;return path end},
    HOME_SESSION={}, logger={info=function() end},
    HomeView={
        is_shown=function() return true end,
        update_hero=function(hero) rendered=hero; return true end,
        current=function() return {opts={}} end,
    },
},{__index=_G})
for _,name in ipairs({"_home_authoritative_recent_candidate","_home_apply_recent_snapshot_to_home"}) do
    local first=assert(source:find("function Plugin:"..name.."(",1,true))
    local after=assert(source:find("\nfunction Plugin:",first+1,true))
    local chunk=assert(loadstring(source:sub(first,after-1)))
    setfenv(chunk,env)()
end

recent={key="book:b",book_id="b",file="/library/b.epub",seq=4,
    read_at=30,local_display_progress=35,local_display_progress_at=30}
plugin._home_unified_all={{bookId="a"},
    {bookId="b",title="Parked shelf",cloudUpdatedAt=10},
    {bookId="b",title="Later duplicate"}}
history={{bookId="b",title="History entry"}}
assert(plugin:_home_apply_recent_snapshot_to_home("test"))
assert(rendered.title=="Parked shelf" and rendered.progress==35 and rendered.recent_seq==4)
assert(history_reads==0,"Closing this book should not reload local history")
assert(normalized_paths<=1,"Matching by book ID should not normalize every shelf path")

recent={key="file:/library/local.epub",file="/library/local.epub",seq=5,read_at=40}
history={{file=recent.file,title="Local history entry"}}
plugin._home_unified_all={{file=recent.file,local_folder=true}}
assert(plugin:_home_apply_recent_snapshot_to_home("test"))
assert(history_reads==1 and rendered.title=="Local history entry" and rendered.file==recent.file)
plugin._home_unified_all={{file=recent.file,title="Local shelf entry"}}
assert(plugin:_home_apply_recent_snapshot_to_home("test"))
assert(history_reads==1 and rendered.title=="Local shelf entry")

recent={key="book:remote",book_id="remote",file="/library/renamed.epub",seq=6,title="Saved title"}
history={{file=recent.file,bookId="different",title="Same file, different book"}}
assert(plugin:_home_apply_recent_snapshot_to_home("test"))
assert(history_reads==2 and rendered.title=="Saved title" and rendered.book_id=="remote")
recent=nil
assert(not plugin:_home_apply_recent_snapshot_to_home("test"))
assert(history_reads==2,"No recent book should require no history read")
print("Parked home uses the matching shelf row, retains recent progress, and reads history on a miss.")

-- FileManager hands off to ReaderUI; each owns a separate plugin instance,
-- but both operate on the same stacked home shell.
local parkings, samples, collections=0,0,0
local shell={opts={},_clear_inactive_section_cache=function() parkings=parkings+1 end}
env.live_widget=shell
env.HomeView={prune_duplicates=function() end}
env.UIManager={isWidgetShown=function(_,widget) return widget==shell end}
env.RuntimePressure={memory_snapshot=function(force)
    assert(force)
    samples=samples+1
    return {available_kb=5000}
end}
env.collectgarbage=function(action,step)
    assert(action=="step" and step==96)
    collections=collections+1
end
env.logger.dbg=function() end
local home_file=assert(io.open("miuread.koplugin/miuread/home_view.lua","rb"))
local home_source=home_file:read("*a")
home_file:close()
local first=assert(home_source:find("function HomeView.current()",1,true))
local after=assert(home_source:find("function HomeView.suspend()",first,true))
setfenv(assert(loadstring(home_source:sub(first,after-1))),env)()

first=assert(source:find("function Plugin:_close_home_for_reader(",1,true))
after=assert(source:find("\nfunction Plugin:",first+1,true))
setfenv(assert(loadstring(source:sub(first,after-1))),env)()
local function instance(is_reader)
    return setmetatable({
        ui=is_reader and {document={}} or {},
        stopped=0, closed=0,
        _home_enabled=function() return true end,
        _home_stop_background=function(self,_,opts)
            assert(opts.defer_home_preferences)
            self.stopped=self.stopped+1
        end,
        _close_miuread_transients=function(self) self.closed=self.closed+1 end,
        _active_reader_ui=function() return nil end,
        _set_foreground=function(self,page) self.foreground=page end,
    },{__index=plugin})
end
local home_owner, reader_owner=instance(false), instance(true)
assert(home_owner:_close_home_for_reader("handoff"))
assert(reader_owner:_close_home_for_reader("reader ready"))
assert(reader_owner:_close_home_for_reader("resume into reader"))
for _,owner in ipairs({home_owner,reader_owner}) do
    assert(owner._desktop_frozen and owner._home_view==shell)
    assert(owner.stopped==1 and owner.closed==1)
end
assert(home_owner.foreground=="reader_pending" and reader_owner.foreground=="reader")
assert(parkings==1 and samples==2 and collections==1,
    string.format("shared shell parks=%d samples=%d GC steps=%d", parkings,samples,collections))
-- Returning to the desktop reactivates input; it must park again on the next book.
shell._miu_input_suspended=false
home_owner._home_background_stopped_for_reader=false
assert(home_owner:_close_home_for_reader("opening next book"))
assert(parkings==2 and samples==4 and collections==2 and home_owner.stopped==2)
env.live_widget=nil
local native_reader=instance(true)
assert(native_reader:_close_home_for_reader("native reader without home shell"))
assert(native_reader._home_view==nil and native_reader.foreground=="reader")
assert(native_reader.stopped==1 and native_reader.closed==1 and samples==4)
print("FileManager and ReaderUI each freeze their own work and park the shared home shell once.")
