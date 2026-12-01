local bit=require("bit")
local Coins=require("miuread.eink_bookcoins")
local Entitlements=require("miuread.eink_entitlements")
local M={}

local WHOLE,CHAPTERS,FREE,LIMITED,TRIAL,MEMBER,PAID=1,2,32,64,524288,4096,1048576
local function yes(value)
    return value==true or (tonumber(value) or 0)>0
end

function M.is_book(book)
    local source=book.unified_source or book.external_source
    return (source==nil or source=="weread") and tostring(book.bookId or book.book_id or ""):match("^%d+$")~=nil
end

function M.fields(book)
    return {bookId=book.bookId or book.book_id,paid=book.paid,intergrateAttr=book.intergrateAttr,
        payType=book.payType,price=book.price,soldout=book.soldout,mcardDiscount=book.mcardDiscount,
        maxFreeChapter=book.maxFreeChapter,shortTimeRead=book.shortTimeRead}
end

local function days(seconds)
    local n=math.floor(seconds/86400)
    return n>0 and ("还剩 "..n.." 天") or "不足 1 天"
end

function M.describe(book,member,tips,now,detailed)
    now=now or os.time()
    local pay=tonumber(book.payType)
    local function flag(mask) return bit.band(pay or 0,mask)~=0 end
    local owned=yes(book.paid) or (detailed and book.paid==nil and bit.band(tonumber(book.intergrateAttr) or 0,1)~=0)
    local permanent=member and member.permanent==true
    local elapsed=member and math.max(0,now-(member.observed_at or now)) or 0
    local remaining=member and math.max(0,(member.remaining or 0)-elapsed) or 0
    local active=permanent or (member and not member.expired and remaining>0 and (not member.expires or member.expires>now))
    local paid=active and (permanent or (member.paying and (member.paid_remaining or 0)>elapsed))
    local trial=0
    if active and not paid then
        if member.paying and member.paid_remaining~=nil then trial=remaining
        else trial=math.max(0,(member.trial_remaining or 0)-elapsed) end
    end
    local paid_only=flag(PAID) or (tips and tonumber(tips.payingType)==1)
    local included=paid_only or flag(MEMBER) or (tips and yes(tips.canFreeRead))
    local loan=type(book.shortTimeRead)=="table" and book.shortTimeRead
    local loan_end=loan and tonumber(loan.expireTime)
    local trial_sample=flag(TRIAL) or (tonumber(book.maxFreeChapter) or -1)>0
    local can_buy=not owned and Coins.can_offer(book)
    if owned then return {badge="已购买",text="你已购买本书",owned=true} end
    if flag(FREE) then return {badge="免费可读",text="本书免费可读"} end
    if loan_end and loan_end>now and yes(loan.active) then
        return {badge="借阅可读",text="借阅可读 · "..os.date("%m月%d日 %H:%M",loan_end).." 到期",can_buy=can_buy}
    end
    if flag(LIMITED) then return {badge="限时免费",text="本书限时免费 · 以打开时的权益为准"} end
    if included then
        local source=paid_only and "仅付费会员可读" or "本书支持会员权益"
        if paid then
            return {badge="会员可读",text=source.." · 你已是付费会员",can_buy=can_buy}
        end
        if not paid_only and trial>0 then
            return {badge="体验卡可读",text="本书支持体验卡 · "..days(trial),can_buy=can_buy}
        end
        if not paid_only and active then
            return {badge="会员可读",text="本书支持会员权益 · 你的权益有效",can_buy=can_buy}
        end
        return {badge=paid_only and "付费专享" or "支持会员",
            text=source..(not member and " · 账户权益待确认"
                or (paid_only and " · 当前无有效付费会员" or " · 当前无有效会员权益")),
            can_buy=can_buy,trial_sample=trial_sample}
    end
    if trial_sample then return {badge="可试读",text="本书提供试读",can_buy=can_buy,trial_sample=true} end
    if flag(CHAPTERS) and not flag(WHOLE) then
        return {badge="按章购买",text="本书按章购买",chapter_only=true}
    end
    if detailed and flag(WHOLE) and can_buy and tips and tips.canFreeRead~=nil then
        return {badge="可购买",text="本书可用书币购买",can_buy=true}
    end
    if pay and flag(WHOLE) and can_buy then return {badge="可购买",can_buy=true} end
    return {can_buy=can_buy}
end

function M.load(client,id,account)
    local book=client:book(id,true)
    account=account or {}
    local now=os.time()
    local opts={timeout={3,5},no_auth_recovery=true}
    if not account.member then
        local ok,raw=pcall(client.membership_summary,client,opts)
        if ok and type(raw)=="table" and (raw.remainTime~=nil or raw.permanent~=nil) then
            account.member=Entitlements.summary(raw,now)
            account.member.observed_at=now
        end
    end
    local tips
    local pay=tonumber(book.payType) or 0
    if not yes(book.paid) and bit.band(pay,FREE+LIMITED+MEMBER+PAID)==0 then
        local ok,value=pcall(client.request,client,"GET","/reader/tips",{bookId=id,from="reader"},"online_access",opts)
        if ok and type(value)=="table" and (value.bookId==nil or value.bookId=="" or tostring(value.bookId)==id) then tips=value end
    end
    local view=M.describe(book,account.member,tips,now,true)
    local quote
    if view.can_buy or view.chapter_only then
        if not account.funds then
            local ok,funds=pcall(Coins.balance,client,opts)
            if ok and (funds.total~=nil or funds.gift~=nil) then account.funds=funds end
        end
        quote=Coins.quote(client,id,nil,{book=book,member=account.member,funds=account.funds or {},preview=true,preview_account_checked=true})
        if quote.state=="chapter_required" then quote.balance=account.funds and account.funds.total end
    end
    return {book=M.fields(book),tips=tips,quote=quote,account=account,checked_at=now}
end

function M.text(view,quote,fallback,pending)
    local lines={}
    if view.text then lines[#lines+1]=view.text end
    if quote and quote.price then
        lines[#lines+1]=string.format("整本价格 %.2f 书币",quote.price/100)
    elseif quote and quote.state=="chapter_required" then
        if not view.chapter_only then lines[#lines+1]="本书按章购买" end
    elseif view.can_buy and (not quote or quote.state~="unsupported") then
        lines[#lines+1]=pending and "正在核对书价和余额…" or (fallback or "书价暂未取得")
    end
    if quote and quote.balance then
        lines[#lines+1]=string.format("我的余额 %.2f 书币",quote.balance/100)
    elseif quote and quote.price then
        lines[#lines+1]="我的余额暂未取得"
    end
    if #lines==0 then return fallback or (pending and "正在核对阅读权益…" or "权益暂未确认") end
    return table.concat(lines,"\n")
end

return M
