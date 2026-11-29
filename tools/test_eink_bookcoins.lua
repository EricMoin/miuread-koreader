package.path="./miuread.koplugin/?.lua;"..package.path
package.loaded["miuread.protocol"]={}
local Coins=require("miuread.eink_bookcoins")
local id="1234"
local writes={}
local book={title="测试书",payType=1,price=10}
local chapter={chapterUid=8,title="测试章",price=3}
local balance={balance=20,giftBalance=0}
local renew_membership=false
local result_kind="success"
local balance_unavailable=false
local client={}
function client:book(book_id,details)
    assert(book_id==id and details)
    return book
end
function client:membership_summary()
    return {expired=0,expiredTime=renew_membership and (os.time()+3600) or 0}
end
function client:catalog(book_id,refresh)
    assert(book_id==id and refresh==true)
    return {updated={chapter}}
end
function client:request(method,path,fields,stage,opt)
    assert(method=="POST" and stage=="account")
    assert(fields.pf=="wechat_wx-2001-android-100-weread" and fields.release==1 and fields.zoneid=="1")
    if path=="/pay/balance" then
        if balance_unavailable then error("no balance response",0) end
        return balance
    end
    assert(path=="/pay/buyBook" or path=="/pay/buyChapters")
    assert(opt.single_dispatch and opt.include_service_error_code)
    writes[#writes+1]={path=path,fields=fields}
    if result_kind=="insufficient" then
        balance.balance=1
        error("error_code=-2112",0)
    end
    if result_kind=="unclear" then error("network timeout",0) end
    if path=="/pay/buyBook" then book.paid=1 else chapter.paid=1 end
    balance.balance=balance.balance-fields.price
    return {price=fields.price,balance=balance.balance,succ=true}
end

assert(Coins.preview_text(Coins.preview(client,id))=="书价 10.00 书币\n余额 20.00 书币")
balance_unavailable=true
assert(Coins.preview_text(Coins.preview(client,id))=="书价 10.00 书币\n余额暂未取得")
balance_unavailable=false
assert(#writes==0)
local offer=Coins.quote(client,id,"8")
assert(offer.state=="ready" and offer.scope=="book" and offer.price==1000)
local receipt=Coins.submit(client,offer)
assert(receipt.state=="owned" and receipt.debited==1000 and receipt.balance==1000)
assert(#writes==1 and writes[1].fields.price==10 and writes[1].path=="/pay/buyBook")
assert(Coins.submit(client,offer).state=="owned" and #writes==1)

book.paid=nil
book.payType=1+2097152
balance={balance=20,giftBalance=15}
local short=Coins.quote(client,id,"8")
assert(short.state=="insufficient" and short.price==1000 and short.balance==2000 and short.available==500)
assert(Coins.submit(client,offer).state=="insufficient" and #writes==1)
balance.giftBalance=nil
assert(Coins.quote(client,id,"8").state=="unavailable")

book.payType=2
book.mcardDiscount=20
renew_membership=true
balance={balance=9,giftBalance=0}
assert(Coins.quote(client,id,"").state=="chapter_required")
assert(Coins.preview_text(Coins.preview(client,id))=="按章购买\n余额 9.00 书币")
assert(Coins.preview_text(Coins.preview(client,id,"8"))=="本章 2.40 书币\n余额 9.00 书币")
offer=Coins.quote(client,id,"8")
assert(offer.scope=="chapter" and offer.price==240)
chapter.price=4
assert(Coins.submit(client,offer).state=="changed" and #writes==1)
chapter.price=3
result_kind="insufficient"
local rejected=Coins.submit(client,offer)
assert(rejected.state=="insufficient" and rejected.price==240 and rejected.balance==100
    and rejected.available==100 and #writes==2)
local fields=writes[2].fields
assert(writes[2].path=="/pay/buyChapters" and fields.chapterIds=="8" and fields.totalprice==2.4)
assert(fields.isautopay=="0" and fields.isMCard==1)
result_kind="unclear"
balance.balance=9
assert(Coins.submit(client,offer).state=="pending" and #writes==3)
assert(Coins.verify(client,offer).state=="pending" and #writes==3)
chapter.paid=true
assert(Coins.verify(client,offer).state=="owned" and #writes==3)
assert(Coins.verify(client,offer,true).balance==900 and #writes==3)

local file=assert(io.open("miuread.koplugin/main.lua","rb"))
local source=file:read("*a")
file:close()
local first=assert(source:find("function Plugin:_show_weread_bookcoins(",1,true))
local last=assert(source:find("function Plugin:_show_weread_locked_chapter(",first,true))
local plugin={store={auth=function() return {account={vid="42"},login_session_id="fixture"} end,
    get=function(_,_,default) return default end}}
local shown
setfenv(assert(loadstring(source:sub(first,last-1))),setmetatable({
    Plugin=plugin,U={copy=function(value) return value end},
    UIManager={show=function(_,dialog) shown=dialog end},
    ConfirmBox={new=function(_,dialog) return dialog end},
},{__index=_G}))()
function plugin:require_login() return true end
function plugin:_interactive_network_context() return {} end
local quote={state="ready",scope="book",book_title="测试书",price=999,available=8351,balance=8351}
function plugin:_fetch_eink_display(key,_,_,_,done)
    assert(key=="quote-bookcoins:"..id)
    return done(quote)
end
function plugin:_show_miuread_menu(title,rows)
    assert(title=="可用书币不足")
    assert(rows[1].post_text=="9.99 书币" and rows[2].post_text=="83.51 书币")
    assert(rows[3].post_text=="5.00 书币" and rows[4].post_text=="4.99 书币")
    return true
end
plugin:_show_weread_bookcoins{bookId=id}
assert(shown.text:find("价格 9.99 书币",1,true)
    and shown.text:find("账户书币余额 83.51 书币",1,true)
    and shown.text:find("预计购买后余额 73.52 书币",1,true))
quote.available=1500
plugin:_show_weread_bookcoins{bookId=id}
assert(shown.text:find("本次可用书币 15.00 书币",1,true))
quote.state,quote.available="insufficient",500
assert(plugin:_show_weread_bookcoins{bookId=id})
print("Bookcoin quotes, stored balance, discount changes, manual chapters and uncertain purchase readback passed")
