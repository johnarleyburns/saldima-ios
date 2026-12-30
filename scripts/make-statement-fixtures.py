#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/statements: files as banks outside the USA write them, in MT940 and CAMT.053. Everything in them is invented."""
import pathlib

OUT = pathlib.Path(__file__).resolve().parent.parent / "Fixtures/statements"
OUT.mkdir(exist_ok=True)

# A German bank: numbered fields of 27 letters, SEPA words, two days, a payment that came back, and the old alphabet.
german = """:20:STARTUMS
:25:10020030/1234567890
:28C:00001/001
:60F:C251230EUR1000,00
:61:2512301230D45,90N005NONREF//0001
:86:105?00FOLGELASTSCHRIFT?109310?20EREF+R-2025-0815?21MREF+M-77?22SVWZ+Kaffeebohnen Dezember ?23und Filter?30TESTDEFF?31DE021002003000?32RÖSTEREI ALTER HAFEN GMBH?33 & CO KG
:61:2512311231C1250,00N062NONREF
:86:166?00GUTSCHR. UEBERWEISUNG?20SVWZ+Rechnung 1001 vom 12.12.?212025?32ERIKA BEISPIEL
:62F:C251231EUR2204,10
-
:20:STARTUMS
:25:10020030/1234567890
:28C:00002/001
:60F:C251231EUR2204,10
:61:2512310102D300,5N020NONREF
:86:116?00UEBERWEISUNG?20Miete Januar?32WOHNEN AM PARK
:61:2601020102RD45,90N005NONREF
:86:109?00RUECKLASTSCHRIFT?20SVWZ+zurueck?32RÖSTEREI ALTER HAFEN GMBH
:62F:C260102EUR1949,50
-
"""
(OUT / "german.sta").write_bytes(german.replace("\n", "\r\n").encode("latin-1"))

# A Dutch bank: named fields, broken wherever a line is full, inside the envelope of SWIFT, and an overdrawn account.
dutch = """{1:F01TESTNL2AXXXX0000000000}{2:I940TESTNL2AXXXXN}{4:
:20:940S260105
:25:NL00TEST0123456789 EUR
:28C:5
:60F:D260104EUR10,00
:61:2601050105D12,34N544NONREF//1234
/TRCD/0100/
:86:/TRCD/0100//BENM//NAME/BAKKERIJ DE MOLEN/REMI/Brood en koek
jes week 1/ISDT/2026-01-05
:61:2601050105C100,NTRFEREF
:86:/NAME/J. Voorbeeld/REMI/Terug van etentje//EREF/NOTPROVIDED
:62F:C260105EUR77,66
-}
"""
(OUT / "dutch.940").write_text(dutch)


def entry(amount, sign, day, info="", details="", state="<Sts>BOOK</Sts>", currency="CHF", more=""):
    return f"""   <Ntry><Amt Ccy="{currency}">{amount}</Amt><CdtDbtInd>{sign}</CdtDbtInd>{more}{state}<BookgDt><Dt>{day}</Dt></BookgDt><ValDt><Dt>{day}</Dt></ValDt>
    <BkTxCd><Prtry><Cd>X</Cd></Prtry></BkTxCd>{details}{f"<AddtlNtryInf>{info}</AddtlNtryInf>" if info else ""}</Ntry>
"""


def one(name, side, text, amount=None, party=False, reference=""):
    who = f"<Pty><Nm>{name}</Nm></Pty>" if party else f"<Nm>{name}</Nm>"
    money = f'<Amt Ccy="CHF">{amount}</Amt>' if amount else ""
    note = f"<Strd><CdtrRefInf><Ref>{reference}</Ref></CdtrRefInf></Strd>" if reference else f"<Ustrd>{text}</Ustrd>"
    return f"<TxDtls><Refs><EndToEndId>NOTPROVIDED</EndToEndId></Refs>{money}<RltdPties><{side}>{who}</{side}></RltdPties><RmtInf>{note}</RmtInf></TxDtls>"


def statement(number, start, end, first, last, entries, sign="CRDT", currency="CHF"):
    def balance(kind, amount, day):
        return f"""   <Bal><Tp><CdOrPrtry><Cd>{kind}</Cd></CdOrPrtry></Tp><Amt Ccy="{currency}">{amount}</Amt><CdtDbtInd>{sign}</CdtDbtInd><Dt><Dt>{day}</Dt></Dt></Bal>
"""
    return f"""  <Stmt><Id>{number}</Id><CreDtTm>{last}T20:00:00</CreDtTm><Acct><Id><IBAN>CH0000762011623852957</IBAN></Id><Ccy>{currency}</Ccy></Acct>
{balance("OPBD", start, first)}{balance("CLBD", end, last)}{entries}  </Stmt>
"""


def document(body):
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.08">
 <BkToCstmrStmt><GrpHdr><MsgId>1</MsgId></GrpHdr>
{body} </BkToCstmrStmt>
</Document>
"""


# A Swiss bank: two days in one file, several customers in one entry, a payment that is only announced, and the newest form of names.
(OUT / "swiss.xml").write_text(document(
    statement(
        1, "5000.00", "5349.55", "2026-01-05", "2026-01-05",
        entry("150.45", "DBIT", "2026-01-05", details=f"<NtryDtls>{one('Papeterie &amp; Co', 'Cdtr', 'Toner, 2 St&#252;ck', party=True)}</NtryDtls>")
        + entry("500.00", "CRDT", "2026-01-05", "Sammelgutschrift", f"<NtryDtls><Btch><NbOfTxs>2</NbOfTxs></Btch>{one('Anna Muster', 'Dbtr', '', '200.00', True, 'RF18539007547034')}{one('Beat Beispiel', 'Dbtr', 'Rechnung 12', '300.00', True)}</NtryDtls>"))
    + statement(
        2, "5349.55", "5319.55", "2026-01-06", "2026-01-06",
        entry("30.00", "DBIT", "2026-01-06", "Kontof&#252;hrung") + entry("99.00", "DBIT", "2026-01-07", "Vorgemerkt", state="<Sts><Cd>PDNG</Cd></Sts>"))))
