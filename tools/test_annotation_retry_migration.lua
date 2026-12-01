-- Exercise book discovery and the actual upgrade on an in-memory SQLite DB.
package.path = "./miuread.koplugin/?.lua;" .. package.path
local ffi = require("ffi")
ffi.cdef[[
    typedef struct sqlite3 sqlite3;
    typedef struct sqlite3_stmt sqlite3_stmt;
    int sqlite3_open(const char *, sqlite3 **);
    int sqlite3_close(sqlite3 *);
    int sqlite3_exec(sqlite3 *, const char *, void *, void *, void *);
    const char *sqlite3_errmsg(sqlite3 *);
    int sqlite3_prepare_v2(sqlite3 *, const char *, int, sqlite3_stmt **, void *);
    int sqlite3_bind_text(sqlite3_stmt *, int, const char *, int, void *);
    int sqlite3_step(sqlite3_stmt *);
    int sqlite3_column_count(sqlite3_stmt *);
    const unsigned char *sqlite3_column_text(sqlite3_stmt *, int);
    int sqlite3_finalize(sqlite3_stmt *);
]]
local sql = ffi.load("sqlite3")
local db = ffi.new("sqlite3*[1]")
assert(sql.sqlite3_open(":memory:", db) == 0)
local conn = {close = function() end}
local function check(rc)
    if rc ~= 0 then error(ffi.string(sql.sqlite3_errmsg(db[0]))) end
end
function conn:exec(query)
    check(sql.sqlite3_exec(db[0], query, nil, nil, nil))
end
function conn:prepare(query)
    local stmt = ffi.new("sqlite3_stmt*[1]")
    check(sql.sqlite3_prepare_v2(db[0], query, -1, stmt, nil))
    return {
        -- SQLite borrows SQLITE_STATIC strings until the statement is finalized.
        bound = {},
        bind = function(self, ...)
            for i, value in ipairs({...}) do
                self.bound[i] = tostring(value)
                check(sql.sqlite3_bind_text(stmt[0], i, self.bound[i], -1, nil))
            end
            return self
        end,
        step = function()
            local rc = sql.sqlite3_step(stmt[0])
            if rc == 101 then return end -- SQLITE_DONE
            assert(rc == 100, ffi.string(sql.sqlite3_errmsg(db[0]))) -- SQLITE_ROW
            local row = {}
            for i = 0, sql.sqlite3_column_count(stmt[0]) - 1 do
                local value = sql.sqlite3_column_text(stmt[0], i)
                if value ~= nil then row[i + 1] = ffi.string(value) end
            end
            return row
        end,
        close = function(self)
            check(sql.sqlite3_finalize(stmt[0]))
            self.bound = nil
        end,
    }
end
package.loaded["lua-ljsqlite3/init"] = {open = function() return conn end}
package.loaded["miuread.digests"] = {}
package.loaded["miuread.json"] = {}
package.loaded["miuread.util"] = {mkdir = function() end}
package.loaded["logger"] = {}
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(path) return path == "books" and "directory" or "file" end,
    dir = function() return string.gmatch("fixture", "%w+") end,
}

local annotations = require("miuread.local_annotation_database")
local store = {cache_books_dir = "books", book_dir = function() return "books/fixture" end}
annotations.summary(store, "fixture")
for _, previous in ipairs({6, 7}) do
    conn:exec("DELETE FROM local_annotations")
    conn:exec("UPDATE kv SET value='" .. previous .. "' WHERE key='local_annotation_schema_version'")
    local function add(id, kind, state, stage, reason, text, present, remote)
        local stmt = conn:prepare([[INSERT INTO local_annotations
            (book_id,local_id,kind,sync_state,last_stage,last_error,selected_text,present,remote_id)
            VALUES ('fixture',?,?,?,?,?,?,?,?)]])
        stmt:bind(id, kind, state, stage, reason, text, present or 1, remote or ""):step()
        stmt:close()
    end
    add("amp", "highlight", "locate_failed", "locate", "not_found", "A & B")
    add("foot", "thought", "locate_failed", "locate", "footnote_display_not_found:not_found", "C&D")
    add("fetch", "highlight", "metadata_failed", "chapter", "coord_fetch_failed:file.lua: network request failed: nil", "text")
    add("lost", "bookmark", "locate_failed", "locate", "not_found", "A & B")
    add("other", "highlight", "locate_failed", "locate", "not_found", "unrelated")
    add("ambiguous", "highlight", "locate_failed", "locate", "ambiguous", "A & B")
    add("wrong-stage", "highlight", "metadata_failed", "post_rejected", "network request failed", "A & B")
    add("remote", "highlight", "locate_failed", "locate", "not_found", "A & B", 1, "cloud-id")
    add("absent", "highlight", "locate_failed", "locate", "not_found", "A & B", 0)
    for _, state in ipairs({"held_local","synced","unknown","delete_unknown","delete_pending"}) do
        add(state, "highlight", state, "locate", "not_found", "A & B")
    end

    assert(annotations.global_summary(store).upgrade_recheck == 3)
    assert(annotations.pending_books(store)[1].pending == 6)
    local summary = assert(annotations.summary(store, "fixture"))
    assert(summary.synced == 1 and summary.unknown == 1 and summary.held_local == 1)
    assert(summary.pending == 4 and summary.delete_pending == 2 and summary.action_required == 5)
    local stmt = conn:prepare("SELECT local_id FROM local_annotations WHERE sync_state='local_only' ORDER BY local_id")
    assert(stmt:step()[1] == "amp" and stmt:step()[1] == "fetch" and stmt:step()[1] == "foot" and not stmt:step())
    stmt:close()
    assert(annotations.global_summary(store).upgrade_recheck == 0)
    conn:exec([[UPDATE local_annotations SET sync_state='locate_failed',last_stage='locate',
                last_error='not_found' WHERE local_id='amp']])
    assert(annotations.summary(store, "fixture").action_required == 6)
end
check(sql.sqlite3_close(db[0]))
print("Annotation migration requeues only affected local failures, once.")
