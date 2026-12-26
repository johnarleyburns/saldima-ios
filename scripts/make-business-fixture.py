#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/business-desktop.gnucash with GnuCash itself: invoices, payments, a credit note, sales tax
and a bill. Everything in it is invented. Run it with TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash."""
import datetime, os
from gnucash import Session, SessionOpenMode, Account, GncNumeric, Transaction, Split
from gnucash.gnucash_business import *
from gnucash import gnucash_core_c as c
p='business-desktop.gnucash'
if os.path.exists(p): os.remove(p)
s=Session('xml://'+os.path.abspath(p), SessionOpenMode.SESSION_NEW_STORE); b=s.book; r=b.get_root_account()
usd=b.get_table().lookup('CURRENCY','USD')
def acc(n,t,parent=r):
    a=Account(b); parent.append_child(a); a.SetName(n); a.SetType(t); a.SetCommodity(usd); return a
ar=acc('Accounts Receivable',c.ACCT_TYPE_RECEIVABLE); ap=acc('Accounts Payable',c.ACCT_TYPE_PAYABLE); bank=acc('Checking',c.ACCT_TYPE_BANK); inc=acc('Fees',c.ACCT_TYPE_INCOME); inc2=acc('Other',c.ACCT_TYPE_INCOME); exp=acc('Supplies',c.ACCT_TYPE_EXPENSE); tax=acc('Sales Tax',c.ACCT_TYPE_LIABILITY)
cu=Customer(b,'000001',usd,'Example Client'); a=cu.GetAddr(); a.SetName('Pat Example'); a.SetAddr1('1 Hill Rd'); a.SetEmail('p@example.test')
v=Vendor(b,'000001',usd,'Paper House')
tt=TaxTable(b,'Tax',TaxTableEntry(tax,True,GncNumeric(825,100)))
D=datetime.datetime
def inv(id,owner,lines,credit=False,bill=False):
    i=(Bill if bill else Invoice)(b,id,usd,owner,D(2027,1,5))
    if credit: i.SetIsCreditNote(True)
    for (desc,q,pr,ac,t) in lines:
        e=Entry(b,i,D(2027,1,5)); e.SetDescription(desc)
        if credit: q=-q
        e.SetQuantity(GncNumeric(q,100))
        if bill: e.SetBillAccount(ac); e.SetBillPrice(GncNumeric(pr,100)); e.SetBillTaxable(False)
        else:
            e.SetInvAccount(ac); e.SetInvPrice(GncNumeric(pr,100)); e.SetInvTaxable(t); 
            if t: e.SetInvTaxTable(tt); e.SetInvTaxIncluded(False)
    return i
i1=inv('1001',cu,[('Representation',150,20000,inc,False),('Copies',300,33,inc2,False),('More work',100,5000,inc,False)])
i1.PostToAccount(ar,D(2027,1,5),D(2027,2,4),'',True,False)
i1.ApplyPayment(None,bank,GncNumeric(10000,100),GncNumeric(1),D(2027,1,20),'part','77')
i1.ApplyPayment(None,bank,i1.GetPostedLot().get_balance(),GncNumeric(1),D(2027,1,25),'rest','')
i2=inv('1002',cu,[('Taxed',100,10000,inc,True)]); i2.PostToAccount(ar,D(2027,1,6),D(2027,2,5),'memo',True,False)
i3=inv('1003',cu,[('Draft',100,10000,inc,False)])
n=inv('CN1',cu,[('Back',100,2500,inc,False)],credit=True); n.PostToAccount(ar,D(2027,1,7),D(2027,1,7),'',True,False)
bi=inv('B1',v,[('Paper',200,1250,exp,False)],bill=True); bi.PostToAccount(ap,D(2027,1,8),D(2027,2,8),'',True,False)
bi.ApplyPayment(None,bank,GncNumeric(2500,100).neg(),GncNumeric(1),D(2027,1,9),'','')
s.save(); s.end()
