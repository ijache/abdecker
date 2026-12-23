# Invoice format: fields

All fields of the [invoice format](README.md). The column **BT/BG** gives the term from
EN 16931, the European standard for e-invoices; it helps to match other programs and the
messages of the check. **Mandatory** means: without the field no invoice is created
(format error), or the check reports an error.

Overview:

```text
profile  type  number  issueDate  currency  buyerReference  orderReference
period { start, end }  deliveryDate  precedingInvoice { number, issueDate }  note
dueDate  paymentTerms  cashDiscount { days, percent }  paidBy  cardNumber
seller { name, street, line2, postcode, city, country, vatId, taxNumber, id, legalInfo,
         contact { name, phone, email }, electronicAddress, iban, bic, accountName }
buyer { name, street, line2, postcode, city, country, vatId, electronicAddress }
vatMode
lines [ { name, description, itemNumber, quantity, unit, price, vat } ]
attachments [ { file | name + content, description } ]
vat [ { rate, vat } ]
totals { net, vat, gross, prepaid, due }
```

## Invoice

| Field | Meaning | BT/BG | Mandatory / default |
| --- | --- | --- | --- |
| `profile` | `"en16931"`: ZUGFeRD/Factur-X EN 16931, enough for B2B. `"xrechnung"`: XRechnung 3.0, for public authorities or when the customer asks for it | BT-24 | default `"en16931"` |
| `type` | `"invoice"`: invoice (380). `"correction"`: corrected invoice (381), positive amounts | BT-3 | default `"invoice"` |
| `number` | invoice number, sequential and unique | BT-1 | mandatory |
| `issueDate` | invoice date | BT-2 | default: today |
| `currency` | currency, ISO 4217 | BT-5 | default `"EUR"` |
| `buyerReference` | buyer reference; for public authorities the Leitweg-ID | BT-10 | mandatory with `xrechnung` |
| `orderReference` | the customer's order number | BT-13 | |
| `period.start`, `period.end` | invoicing period | BT-73, BT-74 | `period` or `deliveryDate`, see below |
| `deliveryDate` | delivery or service date | BT-72 | |
| `precedingInvoice.number` | number of the corrected invoice | BT-25 | mandatory in the object |
| `precedingInvoice.issueDate` | date of the corrected invoice | BT-26 | |
| `note` | free text on the invoice | BT-22 | |

Time of supply: neither EN 16931 nor XRechnung check it, but § 14 UStG (German VAT law)
requires it on every invoice. So give `period` for a period or `deliveryDate` for a day.

## Payment

| Field | Meaning | BT/BG | Mandatory / default |
| --- | --- | --- | --- |
| `dueDate` | due date | BT-9 | `dueDate` or `paymentTerms` (EN 16931, BR-CO-25); not with `paidBy` |
| `paymentTerms` | payment terms as text | BT-20 | |
| `cashDiscount.days` | cash discount period in days (whole number from 1) | in BT-20 | mandatory in the object |
| `cashDiscount.percent` | cash discount rate in percent | in BT-20 | mandatory in the object |
| `paidBy` | already paid in full, and how: `"cash"`, `"card"`, `"paypal"`, `"transfer"`; see below | BT-81, BT-113 | |
| `cardNumber` | with `"paidBy": "card"`: the last 4 to 6 digits of the card | BT-87 | |
| `seller.iban` | account for the credit transfer | BT-84 | mandatory, except for a correction that is offset and with `paidBy` other than `"transfer"` |
| `seller.bic` | BIC | BT-86 | only with `iban` |
| `seller.accountName` | account holder | BT-85 | only with `iban` |

Payment is by **credit transfer** (payment means 58) to `seller.iban`. A **correction**
without `seller.iban` is **offset** (payment means 97, no bank account); how, is said in
`paymentTerms`, e.g. "We offset the amount against invoice 2026-0815." A refund by credit
transfer to the customer is not part of the format.

**Already paid** (cash at the counter, card, PayPal, payment in advance): `paidBy` says how.
The invoice is then paid in full: abdecker sets `totals.prepaid` (BT-113) to the gross
total, the amount due is 0.00, and `dueDate` and `cashDiscount` are not allowed. For a
partial payment leave out `paidBy` and give `totals.prepaid` (see [Totals](#totals-totals)).

| `paidBy` | Payment means (BT-81) | Notes |
| --- | --- | --- |
| `"cash"` | 10 cash | |
| `"card"` | 48 bank card with `cardNumber`, otherwise ZZZ (mutually defined) with the text "Kartenzahlung" (BT-82) | XRechnung requires the card information for 48 (BR-DE-24-a); `cardNumber` is the last 4 to 6 digits, as on the card receipt, never the whole number (BR-51) |
| `"paypal"` | 68 online payment service, with the text "PayPal" (BT-82) | |
| `"transfer"` | 58 SEPA credit transfer (payment in advance) | needs `seller.iban` |

`seller.iban` is only written with `"transfer"`: with a card XRechnung forbids it
(BR-DE-24-b), and otherwise it would invite paying twice. So the same `seller` fits every
invoice.

From `cashDiscount` abdecker writes the line that XRechnung prescribes for a cash discount
at the end of `paymentTerms`, e.g. `#SKONTO#TAGE=10#PROZENT=2.00#`. The sentence for people
("2 % discount if paid within 10 days") you write into `paymentTerms` yourself.

## Seller (`seller`)

Who issues the invoice (BG-4). Mandatory.

| Field | Meaning | BT/BG | Mandatory / default |
| --- | --- | --- | --- |
| `name` | name or company | BT-27 | mandatory |
| `street` | street and house number | BT-35 | mandatory under § 14 UStG |
| `line2` | additional address line | BT-36 | |
| `postcode` | postcode | BT-38 | mandatory with `xrechnung`, under § 14 UStG always |
| `city` | city | BT-37 | mandatory with `xrechnung`, under § 14 UStG always |
| `country` | country, ISO 3166-1 (two letters) | BT-40 | default `"DE"` |
| `vatId` | VAT identification number | BT-31 | `vatId` or `taxNumber` |
| `taxNumber` | tax number (Steuernummer) | BT-32 | `vatId` or `taxNumber` |
| `id` | identifier of the seller, e.g. the supplier number at the customer | BT-29 | |
| `legalInfo` | legal details: managing directors, register court, register number | BT-33 | for GmbH and AG, see below |
| `contact.name` | contact person | BT-41 | mandatory with `xrechnung` |
| `contact.phone` | phone | BT-42 | mandatory with `xrechnung` |
| `contact.email` | email | BT-43 | mandatory with `xrechnung` |
| `electronicAddress` | electronic address, see below | BT-34 | mandatory with `xrechnung` |
| `iban`, `bic`, `accountName` | see [Payment](#payment) | BT-84, BT-86, BT-85 | |

**Tax number only:** EN 16931 requires an identifier of the seller (BT-29), a registration
number (BT-30) or the VAT ID (BT-31); the tax number alone does not count. If `vatId` and
`id` are missing, abdecker therefore also writes the tax number as identifier (BT-29). This
is allowed and common, for instance for small businesses.

**`legalInfo`:** a GmbH or AG must name its managing directors or board, register court and
register number on business letters (§ 35a GmbHG, § 80 AktG); invoices count as such.

## Buyer (`buyer`)

Who receives the invoice (BG-7). Mandatory.

| Field | Meaning | BT/BG | Mandatory / default |
| --- | --- | --- | --- |
| `name` | name or company | BT-44 | mandatory |
| `street` | street and house number | BT-50 | mandatory under § 14 UStG |
| `line2` | additional address line | BT-51 | |
| `postcode` | postcode | BT-53 | mandatory with `xrechnung`, under § 14 UStG always |
| `city` | city | BT-52 | mandatory with `xrechnung`, under § 14 UStG always |
| `country` | country, ISO 3166-1 (two letters) | BT-55 | default `"DE"` |
| `vatId` | VAT identification number | BT-48 | mandatory with reverse charge |
| `electronicAddress` | electronic address, see below | BT-49 | mandatory with `xrechnung` |

## Electronic addresses

`seller.electronicAddress` and `buyer.electronicAddress` say where e-invoices go (Peppol
and XRechnung both require them). Two ways to write them:

```json
"electronicAddress": "rechnung@muster-it.de"
"electronicAddress": { "scheme": "0204", "id": "04011000-12345-03" }
```

A string is an email address (scheme `EM`). Otherwise `scheme` (EAS code) and `id`, both
mandatory. Common schemes: `0204` Leitweg-ID (German public authorities), `9930` German VAT
ID, `0088` GLN.

## VAT (`vatMode`)

The VAT mode applies to the whole invoice:

| `vatMode` | Case | What abdecker writes | `lines[].vat` |
| --- | --- | --- | --- |
| `"standard"` (default) | normal VAT | category S with the rate of each line; one line of the VAT breakdown per rate | mandatory |
| `"reverse-charge"` | reverse charge (§ 13b UStG, service to a business in another EU country) | category AE, 0 %, exemption reason "Steuerschuldnerschaft des Leistungsempfängers", code `VATEX-EU-AE` | not allowed |
| `"small-business"` | small business (§ 19 UStG) | category E, 0 %, exemption reason "Kleinunternehmer gemäß § 19 UStG" | not allowed |

With reverse charge the buyer needs a VAT ID (`buyer.vatId`), usually also another country
(`buyer.country`). Mixed rates (19 % and 7 %) work with `"standard"`: every line has its own
rate.

## Lines (`lines`)

At least one (BG-25). abdecker numbers them 1, 2, 3 …

| Field | Meaning | BT/BG | Mandatory / default |
| --- | --- | --- | --- |
| `name` | name of the service or goods | BT-153 | mandatory |
| `description` | description | BT-154 | |
| `itemNumber` | the seller's item number | BT-155 | |
| `quantity` | quantity | BT-129 | mandatory |
| `unit` | unit, see below | BT-130 | mandatory |
| `price` | net price per unit | BT-146 | mandatory |
| `vat` | VAT rate in percent, e.g. `19` or `7` | BT-152 | mandatory with `"vatMode": "standard"`, otherwise not allowed |

`vat` deliberately has no default: 7 % must not turn into 19 % by accident.

abdecker calculates the line amount (quantity × price, BT-131), rounded to two decimals.

### Units

| `unit` | Meaning | UNECE code |
| --- | --- | --- |
| `"hour"` | hour | HUR |
| `"day"` | day | DAY |
| `"month"` | month | MON |
| `"piece"` | piece | H87 |
| `"lump"` | lump sum | LS |
| `"km"` | kilometre | KMT |

Any other value goes into the invoice unchanged as a UNECE code (recommendation 20), e.g.
`"MTR"` (metre), `"KGM"` (kilogram), `"LTR"` (litre).

## Attachments (`attachments`)

Files that travel with the invoice (BG-24), e.g. a timesheet. Allowed are PDF, PNG, JPEG,
CSV, XLSX and ODS; the type is recognized by the file extension. Each attachment in one of
two forms:

```json
"attachments": [
  { "file": "timesheet-2026-10.pdf", "description": "Timesheet October 2026" },
  { "name": "delivery-note.pdf", "content": "JVBERi0xLjQK...", "description": "Delivery note" }
]
```

| Field | Meaning | BT/BG |
| --- | --- | --- |
| `file` | path of the file, relative to the JSON file (for input from standard input: to the current folder). Command line only | BT-125 |
| `name` | file name with extension, together with `content` | BT-125 |
| `content` | content, base64. Use this on the server, where `file` does not work | BT-125 |
| `description` | description | BT-123 |

Empty files and two attachments with the same name are errors. Attachments are inside the
XML; `abdecker embed` embeds only the XML into the PDF, and the attachments travel within
it.

## VAT amounts (`vat`)

Optional, only with `"vatMode": "standard"`. abdecker calculates the VAT per rate from the
sum of the line amounts. Many programs round the VAT per line instead and add it up; then
the amount on their PDF can differ by a cent or so. In `vat` you give the amount as it is
on your invoice, per rate:

```json
"vat": [ { "rate": 19, "vat": 79.08 } ]
```

| Field | Meaning | BT/BG |
| --- | --- | --- |
| `rate` | VAT rate in percent, as in `lines[].vat` | BT-119 |
| `vat` | VAT amount of this rate, at most two decimals | BT-117 |

abdecker takes the amount if it differs from its own by less than 1.00: the tolerance
EN 16931 allows (rule BR-CO-17). An info (`JSON-VAT`) then says what abdecker would have
calculated. A larger difference, a rate no line has, or a rate given twice is an error.
Rates not listed are calculated. The VAT total, the gross total and the amount due follow
from the amounts taken.

With only one VAT rate, `totals.vat` does the same and is shorter.

## Totals (`totals`)

Optional. abdecker calculates all totals itself. `net`, `gross` and `due` are for
control: if one differs, no invoice is created (`JSON-TOTALS`). Meant for programs that
calculate themselves and want to be sure both agree. `vat` and `prepaid` set amounts.

| Field | Meaning | BT/BG |
| --- | --- | --- |
| `net` | net total: sum of the line amounts | BT-109 |
| `vat` | VAT: sum of the VAT per rate. With one VAT rate taken as given, like an entry of `vat` (see above); otherwise for control | BT-110 |
| `gross` | gross total | BT-112 |
| `prepaid` | already paid, e.g. an invoice for an order paid online; at most the gross total | BT-113 |
| `due` | amount due: gross total minus `prepaid` | BT-115 |

A fully paid invoice has the amount due 0.00 and needs neither `dueDate` nor
`paymentTerms`:

```json
"totals": { "prepaid": 238.00 }
```

Shorter, and with the payment means: `"paidBy": "cash"` (see [Payment](#payment)); a given
`prepaid` must then be the gross total.

## What each case requires

Three sources have a say: **EN 16931**, the European standard (mandatory fields and
calculation rules, applies to every e-invoice, ZUGFeRD/Factur-X included); **XRechnung**,
the German specification with additional rules (mandatory for public authorities, otherwise
only when the customer asks for it); and **§ 14 UStG**, German VAT law. What § 14 UStG
requires (complete addresses, time of supply) no software checks, but it decides whether the
customer may deduct the input VAT.

Always, so already for the shortest invoice ([minimal](../../templates/minimal.json)):

- `number`, `seller`, `buyer` and at least one line with `name`, `quantity`, `unit`,
  `price` and (with `"standard"`) `vat`
- `seller.name` and `buyer.name`, plus the addresses (`street`, `postcode`, `city`)
- `seller.vatId` or `seller.taxNumber`
- `seller.iban` (credit transfer), `"type": "correction"` (offset) or `paidBy` (already paid)
- `dueDate` or `paymentTerms`, unless the invoice is paid
- `period` or `deliveryDate`

In addition, depending on the case:

| Case | What is added |
| --- | --- |
| XRechnung (`"profile": "xrechnung"`) | `buyerReference` (for public authorities the Leitweg-ID), `seller.contact` with name, phone and email, `seller.electronicAddress`, `buyer.electronicAddress`; an IBAN with a wrong check digit gives a warning |
| Reverse charge | `"vatMode": "reverse-charge"`, `buyer.vatId`, no `vat` on the lines |
| Small business | `"vatMode": "small-business"`, no `vat` on the lines |
| Corrected invoice | `"type": "correction"`, `precedingInvoice` with number and date of the corrected invoice |
| Already paid | `paidBy`; with `"transfer"` also `seller.iban`; no `dueDate`, no `cashDiscount` |
| GmbH, AG | `seller.legalInfo` |

The templates except `minimal` also meet the XRechnung rules; take one of them and you have
everything together.
