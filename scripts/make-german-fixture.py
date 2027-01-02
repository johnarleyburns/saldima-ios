#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/germany-desktop.gnucash: a small German business with the fields of its advance return for value
added tax. Everything in it is invented. Needs GnuCash and its Python interface."""
import os
import gnucash
from gnucash import Account, GncNumeric, Session, SessionOpenMode, Split, Transaction
from gnucash import gnucash_core_c as c
P = os.path.abspath("Fixtures/books/germany-desktop.gnucash")
if os.path.exists(P):
    os.remove(P)
s=Session("xml://"+P,SessionOpenMode.SESSION_NEW_STORE); b=s.book; eur=b.get_table().lookup("CURRENCY","EUR"); root=b.get_root_account(); k={}
def acc(name,kind,parent,code=None):
    a=Account(b); (k[parent] if parent else root).append_child(a); a.SetName(name); a.SetType(kind); a.SetCommodity(eur); k[name]=a
    if code: a.SetTaxRelated(True); a.SetTaxUSCode(code)
A,B,I,E,L=c.ACCT_TYPE_ASSET,c.ACCT_TYPE_BANK,c.ACCT_TYPE_INCOME,c.ACCT_TYPE_EXPENSE,c.ACCT_TYPE_LIABILITY
acc("Aktiva",A,None); acc("Bank",B,"Aktiva"); acc("Vorsteuer 19",A,"Aktiva","K66"); acc("Vorsteuer 7",A,"Aktiva","K66"); acc("Vorsteuer EU",A,"Aktiva","K61")
acc("Fremdkapital",L,None); acc("Umsatzsteuer 19",L,"Fremdkapital"); acc("Umsatzsteuer EU",L,"Fremdkapital"); acc("Steuer andere",L,"Fremdkapital","K36"); acc("Vorauszahlung",L,"Fremdkapital","K39")
acc("Umsatz",I,None); acc("Umsatz 19",I,"Umsatz","K81"); acc("Umsatz 7",I,"Umsatz","K86"); acc("Umsatz Rest",I,"Umsatz","K81"); acc("Export",I,"Umsatz","K43"); acc("Andere Satz",I,"Umsatz","K35"); acc("EU Liefer",I,"Umsatz","K41")
acc("Aufwand",E,None); acc("Waren",E,"Aufwand"); acc("EU Waren",E,"Aufwand","K89"); acc("Leistung 13b",E,"Aufwand","K84"); acc("Alt",E,"Aufwand","K999"); acc("Eigen",c.ACCT_TYPE_EQUITY,None)
def tx(d,m,y,text,*sides):
    t=Transaction(b); t.BeginEdit(); t.SetCurrency(eur); t.SetDate(d,m,y); t.SetDescription(text)
    for n,v in sides:
        x=Split(b); x.SetParent(t); x.SetAccount(k[n]); x.SetValue(GncNumeric(v,100)); x.SetAmount(GncNumeric(v,100))
    assert sum(v for _,v in sides)==0; t.CommitEdit()
tx(5,12,2025,"alt",("Bank",11900),("Umsatz 19",-10000),("Umsatzsteuer 19",-1900))
tx(5,1,2026,"Rechnung 1",("Bank",119119),("Umsatz 19",-100099),("Umsatzsteuer 19",-19020))
tx(6,1,2026,"Rechnung 2",("Bank",10783),("Umsatz 7",-10078),("Umsatzsteuer 19",-705))
tx(7,1,2026,"Rechnung 3",("Bank",5055),("Umsatz Rest",-5055))
tx(8,1,2026,"Gutschrift",("Bank",-1190),("Umsatz 19",1000),("Umsatzsteuer 19",190))
tx(9,1,2026,"Export",("Bank",70050),("Export",-70050))
tx(10,1,2026,"Ander",("Bank",11050),("Andere Satz",-10000),("Steuer andere",-1050))
tx(12,1,2026,"Einkauf",("Waren",20000),("Vorsteuer 19",3800),("Bank",-23800))
tx(13,1,2026,"Buch",("Waren",1000),("Vorsteuer 7",70),("Bank",-1070))
tx(14,1,2026,"EU",("EU Waren",30099),("Vorsteuer EU",5719),("Umsatzsteuer EU",-5719),("Bank",-30099))
tx(15,1,2026,"13b",("Leistung 13b",10050),("Bank",-10050))
tx(20,2,2026,"Februar",("Bank",1190),("Umsatz 19",-1000),("Umsatzsteuer 19",-190))
tx(21,2,2026,"Zahlung",("Umsatzsteuer 19",10000),("Vorsteuer 19",-3800),("Bank",-6200))
tx(1,4,2026,"Q2",("Bank",1190),("EU Liefer",-1190))
s.save(); s.end()
