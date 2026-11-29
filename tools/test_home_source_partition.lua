-- Verify provider ownership even when generated EPUBs sit inside a local directory.
package.path="./miuread.koplugin/?.lua;"..package.path
package.loaded.datastorage={getSettingsDir=function() return "/settings" end,getDataDir=function() return "/app" end}
package.loaded.luasettings={open=function()
    return {readSetting=function(_,k) if k=="zlibrary_download_dir" then return "/zed" end end}
end}
package.loaded.pluginloader={getPluginInstance=function() end}
package.loaded.logger={warn=function() end}
package.loaded["miuread.util"]={}
local files={["/settings/zlibrary.lua"]="file",["/zed"]="directory",["/zed/shared.epub"]="file",
    ["/zed/z-book.epub"]="file",["/library/shared.epub"]="file",["/library/article.html"]="file",
    ["/library/off-shelf.epub"]="file",["/other/history.epub"]="file"}
package.loaded["libs/libkoreader-lfs"]={
    attributes=function(path,field)
        if field=="mode" then return files[path] end
        if files[path] then return {mode=files[path],modification=100} end
    end,
    dir=function(path)
        assert(path=="/zed")
        local i,result=0,{"shared.epub","z-book.epub"}
        return function() i=i+1; return result[i] end
    end,
}
package.loaded["miuread.local_library"]={
    normalize=function(path) return tostring(path or "") end,
    book_from_path=function(path) return {file=path,title=path:match("[^/]+$"),local_file=true,source="local"} end,
}
local Library=require("miuread.unified_library")
local input={
    account={{bookId="remote",title="Remote only"},{bookId="download",title="Downloaded"}},
    generated={{book_id="download",file="/zed/shared.epub"},{book_id="off-shelf",file="/library/off-shelf.epub"}},
    mp_articles={{unified_source_id="article",file="/library/article.html",title="Article"}},
    local_rows={
        {file="/zed/shared.epub",title="Same managed file"},{file="/library/shared.epub",title="Same name, different file"},
        {file="/library/article.html",title="Article discovered by filesystem"},{file="/zed/z-book.epub",title="Z book"},
        {file="/library/off-shelf.epub",title="Other managed file"},
    },
    recent_local={
        {file="/zed/shared.epub",read_at=30},{file="/library/shared.epub",read_at=20},
        {file="/other/history.epub",read_at=10},{file="/library/article.html",read_at=25},
    },
    weread_state="ready",
}
local data=Library.build(input)
assert(#data.all==6 and #data.shelf==5 and #data.device==1)
assert(data.device[1].file=="/library/shared.epub")
local weread=Library.apply(data.shelf,{source="weread"},"shelf")
assert(#weread==3)
local downloaded,off_shelf
for _,book in ipairs(weread) do
    if book.book_id=="download" then downloaded=book end
    if book.book_id=="off-shelf" then off_shelf=book end
end
assert(downloaded.local_available and downloaded.file=="/zed/shared.epub" and downloaded.in_shelf)
assert(off_shelf.local_available and not off_shelf.in_shelf)
assert(#Library.apply(data.shelf,{source="zlibrary"},"shelf")==1)
assert(#Library.apply(data.shelf,{source="wechat_mp"},"shelf")==1)
assert(Library.managed_source(data.files,"/zed/shared.epub")=="weread")
assert(not Library.managed_source(data.files,"/library/shared.epub"))
assert(#Library.apply(data.recent,{source="local"},"recent")==2)
assert(#Library.apply(data.recent,{source="weread"},"recent")==1)
assert(#Library.apply(data.recent,{source="wechat_mp"},"recent")==1)
assert(Library.section_source("device","weread")=="local")
assert(Library.section_source("shelf","all")=="weread")
assert(Library.section_source("shelf","local")=="weread")
assert(Library.section_source("recent","local")=="local")
input.weread_state="logged_out"
data=Library.build(input)
weread=Library.apply(data.shelf,{source="weread"},"shelf")
assert(#weread==2 and weread[1].local_available and weread[2].local_available)
assert(not weread[1].in_shelf and not weread[2].in_shelf)
assert(#data.device==1 and data.device[1].file=="/library/shared.epub")
print("Source partition preserves downloads, local namesakes, article ownership, recents and offline books")

-- Exercise the production plugin's small entry-point methods with device
-- stubs so a section switch can't silently repaint the top card.
local function load_methods(first,last,plugin,env)
    local file=assert(io.open("miuread.koplugin/main.lua","rb"))
    local source=file:read("*a")
    file:close()
    local a=assert(source:find(first,1,true))
    local b=assert(source:find(last,a+1,true))
    env.Plugin=plugin
    setfenv(assert(loadstring(source:sub(a,b-1))),setmetatable(env,{__index=_G}))()
end
local hero={title="Previous reading"}
local plugin={_home_hero=hero,_home_unified_raw=data,_home_sections={shelf={rows={}}}}
load_methods("function Plugin:_home_apply_library_filter","function Plugin:_home_set_library_filter",plugin,{
    HomeView={is_shown=function() return true end},
    UnifiedLibrary=Library,Time={now=function() return 1 end},
})
function plugin:_home_apply_weread_group(rows) return rows end
function plugin:_home_shelf_empty_text() return "Empty" end
function plugin:_home_cancel_visible_page_work() end
function plugin:_home_bump_interaction_generation() end
function plugin:_home_clear_cloud_page_cache() end
function plugin:_home_bump_section_revision() end
function plugin:_home_rebuild_row_indexes() end
function plugin:_home_apply_section(section)
    assert(section=="shelf")
    assert(self._home_hero==hero)
    assert(#self._home_sections.shelf.rows==1)
end
function plugin:_refresh_home_view() error("unexpected full home refresh") end
plugin:_home_apply_library_filter("shelf",{source="wechat_mp"},{})

local online="/settings/miuread/prefetch/book/7-online.epub"
local complete="/books/Book.epub"
local partial="/books/Chapter.epub"
local records={{file=online,variant="online",chapter_uid="7"},{file=complete,complete=true},{file=partial,variant="clean"}}
local book={book_id="book",variants={clean=records[2]},chapters={["7"]={online=records[1],clean=records[3]}}}
local library={session={last_read_path=online,pending={chapter_uid="7",chapter_percent=73}},prefetch_dir="/settings/miuread/prefetch"}
local history={saved={}}
function history:addItem(file) self.saved[#self.saved+1]=file end
package.loaded.readhistory=history
function library:variant() return book.variants.clean end
function library:book() return book end
function library:file_record_fast() return book,records[1] end
local session=library.session
function library:session() return session end
local function copy(row) local result={} for k,v in pairs(row) do result[k]=v end return result end
local host={store=library,_current_document_path=function() end}
package.loaded["miuread.online_cache"]={
    is_online_file=function(_,path) return path==online end,
    is_limited_file=function() return false end,
    reusable=function(record) return record~=nil and record.file~=nil end,
    matches=function(_,id,uid,path) return id=="book" and uid=="7" and path==online end,
}
load_methods("function Plugin:_whole_offline_record","local function mp_date",host,{
    normalized_reader_file=function(path) return path end,
    LocalLibrary=require("miuread.local_library"),
    U={file_exists=function() return true end,file_size=function() return 12 end,copy=copy,
        clamp=function(v,a,b) return math.max(a,math.min(b,v)) end},
})
host:_register_online_history_filter()
history:addItem(online)
history:addItem(complete)
history:addItem("/separate/7-online.epub")
assert(#history.saved==2 and history.saved[1]==complete)
assert(host:_preferred_record("book").file==complete)
local handoff=assert(host:_whole_online_resume(complete,"book"))
assert(handoff.position.chapter_uid=="7" and handoff.position.chapter_ratio==.73)
local identify=library.file_record_fast
function library:file_record_fast() end
assert(host:_whole_online_resume(complete,"book").position.chapter_uid=="7")
library.file_record_fast=identify
records[2].restricted_chapter_count=2
assert(host:_preferred_record("book").file==online)
records[2].restricted_chapter_count=0
session.last_read_path=partial
assert(host:_preferred_record("book").file==partial)
session.last_read_path="/missing/online/8-online.epub"
session.pending={chapter_uid="8",chapter_percent=35}
records[2].restricted_chapter_count=1
local missing,_,visited=host:_home_resume_record("book")
assert(missing==nil and visited,"continue must not choose an unrelated downloaded chapter")
session.pending={chapter_uid="7",chapter_percent=35}
local resume,position=host:_home_resume_record("book")
assert(resume==records[3] and position.chapter_uid=="7")
records[2].restricted_chapter_count=0
assert(host:_home_resume_record("book")==records[2],"whole file covers the saved position")
assert(Library.section_source("recent","all")=="all")
print("Home filters, hidden history, and complete-book handoff passed")

-- After verifying a fallback edition, looking for the last-read path should
-- not check the filesystem for every other chapter. Still verify exact and
-- renamed matches; a missing or expired saved chapter must not win.
do
    local cache=require("miuread.online_cache")
    local real_reusable=cache.reusable
    local visited_files={}
    cache.reusable=function(record)
        if not record then return false end
        visited_files[#visited_files+1]=record.file
        return not record.missing and not record.online_expires
    end
    local fallback={file="/books/fallback.epub"}
    local resumed={file="/books/renamed.epub",original_file="/books/previous.epub"}
    local data={variants={clean=fallback},chapters={}}
    for i=1,500 do data.chapters[i]={clean={file="/books/"..i..".epub"}} end
    data.chapters[501]={notes=resumed}
    local book_host=setmetatable({store={
        session=function() return {last_read_path="/books/previous.epub"} end,
        book=function() return data end,
    },_whole_offline_record=function() end},{__index=host})
    assert(book_host:_preferred_record("book")==resumed)
    assert(#visited_files==2 and visited_files[1]==fallback.file and visited_files[2]==resumed.file)
    resumed.missing=true
    assert(book_host:_preferred_record("book")==fallback)
    resumed.missing=nil
    resumed.online_expires=1
    assert(book_host:_preferred_record("book")==fallback)
    cache.reusable=real_reusable
end

-- Shelf taps use the same menu before and after a complete download.
local opened,sheet,state,queue,chosen
local full,preferred
local summary_reads=0
local managed={bookId="book",title="Book",source="weread"}
local shell={store={},book_delete_service={summary=function()
    summary_reads=summary_reads+1
    return {has_local=preferred~=nil,variants=full and {full} or {},
        downloaded_chapter_count=preferred and not full and preferred.variant~="online" and 1 or 0}
end}}
local env={
    U={copy=copy,file_exists=function(path) return path==complete or path==partial or path==online end,
        trim=function(value) return value end},
    Protocol={is_mp=function() return false end,is_mp_account=function() return false end},
    UnifiedLibrary={canonical_source=function(row) return row.source end},
    ActionSheet={show=function(options) sheet=options end},
    BookIntegrity={partial_repairs=function() return {} end},
    BookLocalFilesDialog={open_generated=function(_,id) chosen="files:"..id end,
        open_variant=function(_,id,kind) chosen=id..":"..kind end},
    b4_content_only_options=copy,
    monotonic_wall_time=function() return 20 end,
}
package.loaded["miuread.eink_pdf"]={is_book=function() return false end}
package.loaded["miuread.bookstore"]={shelf_action=function() return nil end}
load_methods("function Plugin:_home_download_is_whole_book","function Plugin:_home_book_key",shell,env)
load_methods("function Plugin:_home_hold_book","function Plugin:_home_action_function_actions",shell,env)
load_methods("function Plugin:_shelf_select","function Plugin:show_shelf_search_dialog",shell,env)
function shell:_download_state() return state or {} end
function shell.store:download_queue() return queue or {} end
function shell:_local_entry_mode() end
function shell:_home_attach_local_record() end
function shell:_whole_offline_record() return full end
function shell:_variant_exists() end
function shell:_preferred_record() return preferred end
function shell:_home_resume_record() return preferred,nil,preferred~=nil end
function shell:_network_radio_hint() return true end
function shell:_finished_status_action() end
function shell:_open_file_direct(path) opened=path; return true end
function shell:_open_eink_book_online() chosen="online"; return true end
function shell:_download_percent() return 37 end
function shell:book_menu() chosen="legacy menu" end
function shell:choose_download_mode(book,opts)
    assert(book.bookId=="book" and opts.annotations==false)
    chosen="start"
end
function shell:show_waiting_downloads() chosen="queue" end
function shell:show_downloads() chosen="downloads" end
local function action(label)
    for _,item in ipairs(sheet.actions) do if item.label==label then return item end end
end
assert(shell:_home_open_book(managed))
assert(not opened and action("下载整本").icon=="cloud-download" and action("目录"))
action("更多").callback()
assert(action("按章节下载"))
assert(shell:_home_open_book(managed))
action("阅读").callback()
assert(chosen=="online")

preferred={file=partial,variant="clean"}
assert(shell:_home_open_book(managed) and not opened)
assert(action("下载整本"))
action("更多").callback()
assert(action("按章节下载（已下载 1 章）"))

full={file=complete,complete=true}
preferred=full
local before_read_menu=summary_reads
assert(shell:_home_open_book(managed) and not opened)
assert(summary_reads==before_read_menu and sheet.subtitle=="整本已下载")
assert(action("本机文件").icon=="download-complete" and not action("按章节下载"))
action("本机文件").callback()
assert(chosen=="files:book")
action("更多").callback()
assert(summary_reads==before_read_menu+1)
assert(action("按章节下载"))
shell:_shelf_select(managed)
assert(chosen=="legacy menu" and not opened)
assert(shell:_home_open_book(managed,nil,nil,true) and opened==complete,"recent-reading shortcut opens directly")

preferred,full=nil,nil
queue={{book={bookId="book"},options={annotations=false,read_online=true}}}
assert(shell:_home_open_book(managed) and action("下载整本"))
queue={{book={bookId="book"},options={annotations=false}}}
assert(shell:_home_open_book(managed) and action("整本等待下载").icon=="history")
action("整本等待下载").callback()
assert(chosen=="queue")
queue=nil
state={book_id="book",status="active",options={annotations=false}}
assert(shell:_home_open_book(managed) and action("查看下载进度").icon=="progress")
action("查看下载进度").callback()
assert(chosen=="downloads")
state.status="failed"
assert(shell:_home_open_book(managed) and action("继续下载整本").icon=="warning")
action("继续下载整本").callback()
assert(chosen=="start")
print("Shelf taps, offline menu, direct resume, and whole-book download states passed")

-- The standalone WeRead shelf also opens an action menu before reading.
-- A partial download must remain manageable without inventorying it on tap.
do
    state,queue,full=nil,nil,nil
    preferred={file=partial,variant="clean"}
    local menu=setmetatable({_has_range_variant=function() return false end},{__index=shell})
    function menu:list(_,items) return items end
    local menu_env={
        normalize=copy,U={merge=copy,file_exists=env.U.file_exists},
        Protocol=env.Protocol,BookLocalFilesDialog=env.BookLocalFilesDialog,
    }
    load_methods("function Plugin:book_menu(","function Plugin:book_details(",menu,menu_env)
    local previous=summary_reads
    local items=menu:book_menu(managed)
    assert(items[1].text=="继续阅读" and items[#items].text=="更多")
    assert(summary_reads==previous)
    local more=items[#items].sub_item_table_func()
    assert(summary_reads==previous+1)
    assert(more[1].text=="按章节下载" and more[#more].text=="相似推荐")
    local local_files=false
    for _,item in ipairs(more) do if item.text=="本机文件" then local_files=true end end
    assert(local_files)
    menu_env.Protocol={is_mp_account=function() return false end,is_mp=function() return true end}
    local pdf=require("miuread.eink_pdf")
    local is_book=pdf.is_book
    preferred=nil
    pdf.is_book=function() return true end
    local mp_items=menu:book_menu(managed)
    for _,item in ipairs(mp_items) do assert(item.text~="更多","empty More menu on MP content") end
    pdf.is_book=is_book
    mp_items=menu:book_menu(managed)
    assert(mp_items[#mp_items].text=="更多" and #mp_items[#mp_items].sub_item_table_func()>0)
end

load_methods("function Plugin:_offline_download_scope","function Plugin:_shelf_select",shell,env)
env.ShelfProgress={is_finished=function() return false end}
env.DownloadResult=require("miuread.download_result")
local stored={}
function shell.store:book() return stored end
local row={bookId="book"}
local function shelf(state,queued)
    shell:_apply_shelf_download_state(row,state or {},queued or {})
    return shell:_shelf_status_text(row)
end
stored={chapters={["1"]={online={file=online,variant="online",eink_content_mode="eink-online"}}}}
assert(shelf()=="未下载" and row.offline_download=="none")
stored.chapters["1"].clean={file=partial,variant="clean"}
assert(shelf()=="已下载部分章节" and row.offline_download=="partial")
full={file=complete,complete=true}
assert(shelf()=="整本已下载" and row.offline_download=="whole")
full=nil
assert(shelf({status="active",book_id="book",options={read_online=true}})=="已下载部分章节")
assert(shelf({status="active",book_id="book",options={annotations=false}})=="下载中 37%")
shell.download_task={is_paused=function() return true end}
assert(shelf({status="active",book_id="book",options={annotations=false}})=="下载已暂停")
assert(shelf({},{book=true})=="等待下载")
stored.chapters={}
assert(shelf()=="未下载" and row.offline_download=="none")
print("Shelf state separates online cache, partial files, verified whole books, and pending jobs")

local marks={
    {book_id="remote",kind="bookmark",xpointer="/body/p[1]"},
    {book_id="remote",kind="bookmark",xpointer="/body/p[2]"},
}
local local_path="/library/marked.epub"
local local_mark="/body/p[3]"
package.loaded.docsettings={
    hasSidecarFile=function(_,path) return path==local_path end,
    open=function() return {readSetting=function()
        return {{page=local_mark,text="本地书签"},{page="/body/p[4]",drawer="lighten",text="本地划线"}}
    end} end,
}
local bookmarks={}
load_methods("function Plugin:show_all_bookmarks","function Plugin:_home_local_book_details",bookmarks,{
    UnifiedLibrary=Library,
    LocalAnnotationDatabase={search_all=function(_,query,limit,kind)
        assert(query=="" and limit==false and kind=="bookmark")
        return marks
    end,annotation_kind=function(entry) return entry.drawer and "highlight" or "bookmark" end},
})
function bookmarks:_annotation_book_title_map() return {remote={title="微信读书样本"}} end
function bookmarks:_home_all_rows()
    return {{file=local_path,title="本地样本",source="local"},{file=local_path,source="local"}}
end
function bookmarks:_annotation_search_excerpt(entry) return entry.text or entry.xpointer end
function bookmarks:_annotation_pending_jump(entry) assert(entry.xpointer==local_mark) end
function bookmarks:_open_file_direct(path,kind) assert(path==local_path and kind=="local"); return true end
function bookmarks:logged_in() return false end
function bookmarks:_show_miuread_menu(title,items)
    assert(title=="全部书签" and #items==2)
    assert(items[1].text=="微信读书样本" and #items[1].sub_item_table_func()==2)
    local entries=items[2].sub_item_table_func()
    assert(items[2].text=="本地样本" and #entries==1 and entries[1].text=="本地书签")
    entries[1].callback()
    return true
end
assert(bookmarks:show_all_bookmarks())
load_methods("function Plugin:_reader_goto_annotation","function Plugin:_reader_annotation_index",bookmarks,{})
bookmarks.ui={bookmark={gotoBookmark=function(_,primary,target)
    assert(primary==local_mark and target==local_mark)
end}}
assert(bookmarks:_reader_goto_annotation({pos0="",start="",xpointer=local_mark}))
print("Offline bookmarks are grouped and use their stored reader location")

-- A unified home rebuild consumes one cloud snapshot and the recursive book list.
-- The folder browser still requests its own direct listing and counts.
do
    local cloud={{bookId="one"}}
    local recursive={{file="/library/sub/book.epub"}}
    local snapshot={books=recursive,direct_books={}}
    local reads,passes=0,{}
    local stop={}
    local function noop() end
    local home={local_shelf_mode="folders",local_shelf_show_folders=true}
    local host={
        library={cached=function() reads=reads+1; return cloud,{} end,
            sort_filter=function(_,rows) return rows end},
        _home_preferences=function() return home,{} end,
        _home_root=function() return "/library" end,
        _home_local_tree_cache=function() return {dirs={["/library"]=snapshot}} end,
        _local_browser_decorate=function(_,cached_snapshot,root,direct)
            assert(root=="/library")
            passes[#passes+1]=direct
            return {},direct and cached_snapshot.direct_books or cached_snapshot.books
        end,
        _shelf_rows=function(_,section,mp_mode,rows)
            assert(section=="generated" and not mp_mode and rows==cloud)
            return {}
        end,
        _prepare_shelf_rows=noop, _home_background_blocked=noop, _active_reader_ui=noop,
        _schedule_online_cache_cleanup=noop, _home_recent_local_rows=function() return {} end,
        _home_cloud_rows=function(_,rows) return rows end, _home_cached_mp_article_rows=noop,
        _home_apply_recent_read_times=function(_,generated,local_rows,recent,account_rows)
            assert(#generated==0 and #recent==0)
            assert(local_rows==recursive and account_rows==cloud)
            error(stop)
        end,
    }
    local env={LocalLibrary={normalize=function(p) return p end},UIManager={},
        HOME_SESSION={},READER_CLOSE={state="idle"},sync_home_session=noop,persist_home_session=noop}
    load_methods("function Plugin:_home_local_shelf_mode","function Plugin:_home_local_set_folder_path",host,env)
    load_methods("function Plugin:_home_miuread_rows","local function normalized_home_time",host,env)
    load_methods("function Plugin:_show_miuread_home_now","function Plugin:show_miuread_home(",host,env)
    local ok,reason=pcall(host._show_miuread_home_now,host)
    assert(not ok and reason==stop,tostring(reason))
    assert(reads==1 and #passes==1 and passes[1]==false)
    assert(home.local_shelf_mode=="folders")
    local _,same_snapshot,counts=host:_home_local_rows({local_shelf_show_books=true})
    assert(same_snapshot==snapshot and counts.books==1 and counts.direct_books==0 and passes[3]==true)
    print("Home rebuild reuses one cloud snapshot and skips the unused direct-folder listing")
end
