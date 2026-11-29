package.path="miuread.koplugin/?.lua;miuread.koplugin/?/init.lua;"..package.path
local Access=require("miuread.book_access_display")
local now=os.time()
local trial={remaining=5*86400,trial_remaining=5*86400,expires=now+5*86400,observed_at=now}
local paid={remaining=5*86400,paid_remaining=86400,paying=true,expires=now+5*86400,observed_at=now}
local owned=Access.describe({paid=1,payType=1048577},nil,nil,now,true)
assert(owned.owned and owned.badge=="已购买" and not owned.can_buy)
local included=Access.describe({payType=4097},trial,nil,now,true)
assert(included.badge=="体验卡可读" and included.text:find("5 天",1,true) and included.can_buy)
local paid_only=Access.describe({payType=1048577},trial,nil,now,true)
assert(paid_only.badge=="付费专享" and not paid_only.trial_sample)
assert(Access.describe({payType=1048577},paid,nil,now,true).badge=="会员可读")
assert(Access.describe({payType=1048577},paid,nil,now+86400,true).badge=="付费专享")
assert(Access.describe({payType=4097},paid,nil,now+86400,true).badge=="体验卡可读")
assert(Access.describe({payType=4097},trial,nil,now+5*86400,true).badge=="支持会员")
assert(Access.describe({payType=1},trial,{payingType=1,canFreeRead=1},now,true).badge=="付费专享")
assert(Access.describe({payType=1,paid=false,intergrateAttr=1},nil,nil,now,true).owned~=true)
assert(Access.describe({payType=1,intergrateAttr=1},nil,nil,now,false).owned~=true)
assert(Access.describe({payType=2},nil,nil,now,true).chapter_only)
assert(Access.describe({payType=32},nil,nil,now,true).badge=="免费可读")
assert(Access.describe({payType=64},nil,nil,now,true).badge=="限时免费")
assert(Access.describe({payType=1,shortTimeRead={active=1,expireTime=now+600}},nil,nil,now,true).badge=="借阅可读")
assert(Access.is_book({bookId=42}) and not Access.is_book({bookId=42,unified_source="local"}))

local requests={books=0,member=0,balance=0}
local client={}
function client:book(id)
    requests.books=requests.books+1
    return {bookId=id,title="测试书",payType=4097,price=9.99,paid=0}
end
function client:membership_summary()
    requests.member=requests.member+1
    return {remainTime=432000,expiredTime=now+432000}
end
function client:request(_,path)
    assert(path=="/pay/balance",path)
    requests.balance=requests.balance+1
    return {balance=83.51,giftBalance=0}
end
local first=Access.load(client,"42")
local second=Access.load(client,"43",first.account)
assert(requests.books==2 and requests.member==1 and requests.balance==1)
assert(second.quote.price==999 and second.quote.balance==8351)
local caption=Access.text(included,second.quote)
assert(caption:find("5 天\n整本价格 9.99 书币\n我的余额 83.51 书币",1,true),caption)
print("Book access distinguishes owned, trial, paid membership, loan and chapter pricing")
