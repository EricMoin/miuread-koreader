local bit=require("bit")
local Entitlements=require("miuread.eink_entitlements")
local M={}

-- BookHelper pay types and MidasPayConfig.PLATFORM from the E-Ink APK.
local BOOK,CHAPTERS,FREE,LIMITED_FREE,PAPER_TRIAL,ONLY_CHARGE=1,2,32,64,524288,2097152
local PLATFORM="wechat_wx-2001-android-100-weread"

local function yes(value)
    return value==true or tonumber(value)==1
end

local function cents(value)
    local n=tonumber(value)
    if n and n>=0 and n<100000000 then return math.floor(n*100+.5) end
end

local function get_chapter(client,id,uid)
    local catalog=client:catalog(id,true)
    for _,chapter in ipairs(catalog.updated or {}) do
        if tostring(chapter.chapterUid)==uid then return chapter end
    end
end

function M.balance(client,options)
    local value=client:request("POST","/pay/balance",
        {pf=PLATFORM,zoneid="1",release=1,onlyLimitFree=0,noSnapshot=0},"account",options)
    return {total=cents(value.balance),gift=cents(value.giftBalance)}
end

local function available_balance(funds,pay_type)
    if bit.band(pay_type,ONLY_CHARGE)~=0 then
        return funds.total and funds.gift and math.max(0,funds.total-funds.gift) or nil
    end
    return funds.total
end

function M.can_offer(book)
    local pay_type=tonumber(book.payType)
    return not yes(book.paid) and not yes(book.soldout)
        and (not pay_type or (bit.band(pay_type,BOOK+CHAPTERS)~=0
            and bit.band(pay_type,FREE+LIMITED_FREE+PAPER_TRIAL)==0))
end

function M.verify(client,order,with_balance)
    local book=client:book(order.id,true)
    local owned=yes(book.paid)
    if not owned and order.scope=="chapter" then
        local chapter=get_chapter(client,order.id,order.uid)
        owned=chapter and yes(chapter.paid)
    end
    if not owned then return {state="pending"} end
    local result={state="owned",whole=yes(book.paid)}
    if with_balance then
        local ok,funds=pcall(M.balance,client)
        if ok then result.balance=funds.total end
    end
    return result
end

function M.quote(client,id,uid,context)
    if type(id)~="string" or not id:match("^%d+$") then return {state="unsupported"} end
    context=context or {}
    local book=context.book or client:book(id,true)
    local pay_type=tonumber(book.payType) or 0
    if yes(book.paid) then return {state="owned"} end
    if (tonumber(book.soldout) or 0)~=0 or bit.band(pay_type,FREE+LIMITED_FREE+PAPER_TRIAL)~=0 then
        return {state="unsupported"}
    end
    local scope,title,raw_price="book",book.title,tonumber(book.price)
    if bit.band(pay_type,BOOK)==0 then
        if bit.band(pay_type,CHAPTERS)==0 then return {state="unsupported"} end
        if type(uid)~="string" or not uid:match("^%d+$") then return {state="chapter_required"} end
        local chapter=get_chapter(client,id,uid)
        if not chapter then return {state="unsupported"} end
        if yes(chapter.paid) then return {state="owned"} end
        if yes(chapter.free) then return {state="unsupported"} end
        scope,title,raw_price="chapter",chapter.title,tonumber(chapter.price)
    end
    local price=cents(raw_price)
    if not price or price==0 then return {state="unsupported"} end
    local discount=tonumber(book.mcardDiscount) or 0
    local member=false
    if not context.preview or (discount>0 and discount<100) then
        local info=context.member
        if not info and not context.preview_account_checked then
            info=Entitlements.summary(client:membership_summary(),os.time())
        end
        context.member=info
        if not info then return {state="unavailable"} end
        member=info.permanent or (not info.expired and (info.expires or 0)>os.time())
    end
    if member and discount>0 and discount<100 then
        price=cents(raw_price*(100-discount)/100)
    end
    if price<=0 then return {state="unsupported"} end
    local funds=context.funds
    if not funds then
        if context.preview then
            local ok,value=pcall(M.balance,client,{timeout={3,5},no_auth_recovery=true})
            funds=ok and value or {}
        else
            funds=M.balance(client)
        end
    end
    context.funds=funds
    local available=available_balance(funds,pay_type)
    local state=not available and "unavailable" or (available>=price and "ready" or "insufficient")
    return {state=state,id=id,uid=scope=="chapter" and uid or nil,
        scope=scope,title=title,book_title=book.title,price=price,available=available,balance=funds.total,pay_type=pay_type,
        member=member and 1 or 0,cp_name=type(book.cpName)=="string" and book.cpName or ""}
end

function M.preview(client,id,uid)
    local quote=M.quote(client,id,uid,{preview=true})
    if quote.state=="chapter_required" then
        local ok,funds=pcall(M.balance,client,{timeout={3,5},no_auth_recovery=true})
        if ok then quote.balance=funds.total end
    end
    return quote
end

function M.preview_text(quote)
    if not quote then return "正在核对书价和余额…" end
    if quote.state=="owned" or quote.state=="unsupported" then return nil end
    local balance=quote.balance and string.format("余额 %.2f 书币",quote.balance/100) or "余额暂未取得"
    local label=quote.scope=="chapter" and "本章" or "书价"
    if quote.price then return string.format("%s %.2f 书币\n%s",label,quote.price/100,balance) end
    return (quote.state=="chapter_required" and "按章购买" or "书价暂未取得").."\n"..balance
end

function M.submit(client,order)
    local ok,current=pcall(M.quote,client,order.id,order.uid)
    if not ok then return {state="unavailable"} end
    if current.state~="ready" then return current end
    if current.price~=order.price or current.scope~=order.scope or current.pay_type~=order.pay_type
        or current.member~=order.member or current.cp_name~=order.cp_name then return {state="changed"} end
    local payload={bookId=current.id,pf=PLATFORM,zoneid="1",release=1,
        payType=current.pay_type,isMCard=current.member}
    local path
    if current.scope=="book" then
        path="/pay/buyBook"
        payload.price,payload.cpName=current.price/100,current.cp_name
    else
        path="/pay/buyChapters"
        payload.chapterIds,payload.totalprice,payload.isautopay=current.uid,current.price/100,"0"
    end
    local sent,result=pcall(client.request,client,"POST",path,payload,"account",
        {single_dispatch=true,include_service_error_code=true})
    if not sent then
        local code=tonumber(tostring(result):match("error_code=(%-?%d+)"))
            or tonumber(tostring(result):lower():match('"errcode"%s*:%s*(%-?%d+)'))
        if code==-2112 then
            local refreshed,funds=pcall(M.balance,client)
            current.state="insufficient"
            current.balance=refreshed and funds.total or nil
            current.available=refreshed and available_balance(funds,current.pay_type) or nil
            return current
        end
        if code==-2281 or code==-2204 then return {state="changed"} end
    end
    local checked,observed=pcall(M.verify,client,order,true)
    if not checked or observed.state~="owned" then return {state="pending"} end
    local paid=sent and type(result)=="table" and cents(result.price)
    if paid and paid>0 and result.succ~=false and tonumber(result.succ)~=0 then observed.debited=paid end
    return observed
end

return M
