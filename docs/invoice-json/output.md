# Output of `json`

The other direction to the [invoice format](README.md): `abdecker json` (server:
`POST /json`) writes an existing e-invoice as JSON, whether XRechnung, ZUGFeRD/Factur-X or
UBL, as PDF or XML. Meant for further processing: import into accounting, scripts,
spreadsheets.

```sh
abdecker json invoice.pdf -o invoice.json
```

The output is a **reduced, flat view**, not the whole invoice model. Where a field means the
same as in the invoice format, it has the same name. Added is what further processing needs
and the format does not know: line amounts, VAT breakdown, allowances and charges,
prepayments.

The output is **not an input for `create`**. Many fields match, but not all (see the column
"as `create`"), and a foreign invoice can hold more than the format can express.

## Structure

```json
{
  "file": "invoice.pdf",
  "result": "ok",
  "syntax": "cii",
  "profile": "en16931",
  "xrechnungVersion": "",
  "invoice": { ... },
  "messages": []
}
```

| Field | Meaning |
| --- | --- |
| `file` | the file read, as given |
| `result` | `ok`, otherwise why not: `no-invoice`, `unknown-format`, `file-error`, `broken-pdf`, `broken-xml`, `encrypted`, `unsupported`, `invalid-data`, `internal-error` |
| `syntax` | `cii`, `ubl-invoice`, `ubl-creditnote`, `zugferd1` |
| `profile` | `minimum`, `basicwl`, `basic`, `comfort`, `en16931`, `extended`, `xrechnung`, `peppol` |
| `xrechnungVersion` | e.g. `3.0` with `xrechnung`, otherwise empty |
| `invoice` | the invoice, see below; `{}` if `result` is not `ok` |
| `messages` | messages while reading, each `{ "severity", "level", "code", "origin", "group", "text" }`; `severity` and `level` are `info`, `warning` or `error` (`level` is one lower if the message is `relaxed`) |

The output contains **no check**; for that there is `abdecker check --json`.

## The invoice (`invoice`)

Empty fields are left out. Amounts, quantities and rates are JSON numbers, written exactly as
in the invoice (`95.00` stays `95.00`); if you need them exact, read them as text. Elements
of a list are always kept, as `{}` if need be, so that the lines match the invoice.

Column **as `create`**: ✓ = same meaning and notation as in the invoice format; ≈ = same
meaning, but differences (see note); empty = only in the output.

| Field | Meaning | BT/BG | as `create` |
| --- | --- | --- | --- |
| `typeCode` | type of invoice as code: 380 invoice, 381 correction, 384, 389 … | BT-3 | ≈ instead of `type` |
| `number` | invoice number | BT-1 | ✓ |
| `issueDate` | invoice date | BT-2 | ✓ |
| `dueDate` | due date | BT-9 | ✓ |
| `currency` | currency | BT-5 | ✓ |
| `buyerReference` | buyer reference | BT-10 | ✓ |
| `orderReference` | order number | BT-13 | ✓ |
| `period.start`, `period.end` | invoicing period | BG-14 | ✓ |
| `deliveryDate` | delivery date | BT-72 | ✓ |
| `precedingInvoice.number`, `.issueDate` | corrected invoice (the first one, if several) | BG-3 | ✓ |
| `note` | free text; several notes separated by a line break | BT-22 | ✓ |
| `paymentTerms` | payment terms, complete | BT-20 | ≈ includes the cash discount lines |
| `seller` | seller, see below | BG-4 | ✓ |
| `buyer` | buyer, see below | BG-7 | ✓ |
| `paymentMeans` | payment means as code: 58 credit transfer, 59 direct debit, 97 offset … | BT-81 | |
| `lines` | lines, see below | BG-25 | ✓ |
| `allowancesCharges` | allowances and charges on document level, see below | BG-20, BG-21 | |
| `vat` | VAT breakdown, see below | BG-23 | ≈ `create` takes `rate` and `vat` |
| `totals` | totals, see below | BG-22 | ✓ |
| `attachments` | attachments, only the details, without content | BG-24 | ≈ other fields |

Notes:

- **`typeCode`** is the code itself; `create` knows only `"type": "invoice"` (380) and
  `"correction"` (381)
- **`paymentTerms`** is the text as it is in the invoice. An invoice created by `create`
  with `cashDiscount` also has the line `#SKONTO#TAGE=…#PROZENT=…#` here; `cashDiscount`
  itself is not in the output
- No `vatMode`: the output gives the VAT category per line and in `vat`
- No `profile` in `invoice`: it is at the top next to `syntax` and knows all profiles

### `seller` and `buyer`

The same fields as in the invoice format (✓), plus:

| Field | Meaning | BT/BG | as `create` |
| --- | --- | --- | --- |
| `line3` | third address line | BT-162, BT-163 | |
| `country` | country, only if it is in the invoice (no default) | BT-40, BT-55 | ✓ |
| `id` | first identifier of the party | BT-29, BT-46 | ✓ for the seller, for the buyer only in the output |
| `electronicAddress` | always as object `{ "scheme", "id" }`, also for email (`"scheme": "EM"`) | BT-34, BT-49 | ≈ `create` also allows a string for email |
| `iban`, `bic`, `accountName` | for the seller: the first account for the credit transfer | BT-84 to BT-86 | ✓ |

### `lines`

| Field | Meaning | BT/BG | as `create` |
| --- | --- | --- | --- |
| `name` | name | BT-153 | ✓ |
| `description` | description | BT-154 | ✓ |
| `itemNumber` | the seller's item number | BT-155 | ✓ |
| `quantity` | quantity | BT-129 | ✓ |
| `unit` | unit as UNECE code (`HUR`, `H87` …) | BT-130 | ≈ `create` also knows names such as `"hour"`; it takes codes as well |
| `price` | net price per `baseQuantity` | BT-146 | ✓ if `baseQuantity` is missing or 1 |
| `baseQuantity` | quantity the price refers to (e.g. price per 100 pieces) | BT-149 | |
| `net` | net line amount | BT-131 | |
| `vat` | VAT rate in percent, for every category (also 0) | BT-152 | ≈ in `create` only with `"vatMode": "standard"` |
| `vatCategory` | VAT category: S standard, AE reverse charge, E exempt, K intra-community supply, Z, G, O, L, M | BT-151 | |

### `allowancesCharges`

Allowances and charges on the whole invoice (the format does not know them).

| Field | Meaning | BT/BG |
| --- | --- | --- |
| `charge` | `true` = charge, `false` = allowance | |
| `amount` | net amount | BT-92, BT-99 |
| `reason` | reason | BT-97, BT-104 |
| `vat` | VAT rate in percent | BT-96, BT-103 |
| `vatCategory` | VAT category | BT-95, BT-102 |

### `vat`

The VAT breakdown, one line per category and rate. Not to be confused with `lines[].vat`
and `totals.vat`, which are a number each.

| Field | Meaning | BT/BG |
| --- | --- | --- |
| `category` | VAT category as in `lines[].vatCategory` | BT-118 |
| `rate` | VAT rate in percent | BT-119 |
| `net` | taxable amount | BT-116 |
| `vat` | VAT amount | BT-117 |
| `exemptionReason` | exemption reason as text | BT-120 |

### `totals`

| Field | Meaning | BT/BG | as `create` |
| --- | --- | --- | --- |
| `net` | net total (after allowances and charges) | BT-109 | ✓ |
| `vat` | VAT | BT-110 | ✓ |
| `gross` | gross total | BT-112 | ✓ |
| `prepaid` | already paid (prepayments) | BT-113 | ✓ |
| `rounding` | rounding amount | BT-114 | |
| `due` | amount due | BT-115 | ✓ |

### `attachments`

The attachments of the invoice (BG-24), without content. The files themselves are saved by
`abdecker attachments invoice.pdf -o folder`.

| Field | Meaning | BT/BG | as `create` |
| --- | --- | --- | --- |
| `id` | identifier of the attachment | BT-122 | |
| `name` | file name | BT-125 | ✓ |
| `description` | description | BT-123 | ✓ |
| `mimeType` | file type, e.g. `application/pdf` | BT-125 | |
| `uri` | reference to an external document instead of an embedded file | BT-124 | |
| `size` | size in bytes, if embedded | | |

## Example

The template [cash-discount](../../templates/cash-discount.json), created and read back
(shortened):

```json
{
  "file": "cash-discount.xml",
  "result": "ok",
  "syntax": "cii",
  "profile": "en16931",
  "xrechnungVersion": "",
  "invoice": {
    "typeCode": "380",
    "number": "2026-0817",
    "issueDate": "2026-11-14",
    "dueDate": "2026-12-14",
    "currency": "EUR",
    "buyerReference": "KST-4711",
    "orderReference": "PO-2026-1234",
    "period": { "start": "2026-10-01", "end": "2026-10-31" },
    "paymentTerms": "Zahlbar innerhalb von 30 Tagen, bei Zahlung innerhalb von 10 Tagen 2 % Skonto.\n#SKONTO#TAGE=10#PROZENT=2.00#\n",
    "seller": {
      "name": "Muster IT GmbH",
      "country": "DE",
      "vatId": "DE123456788",
      "electronicAddress": { "scheme": "EM", "id": "rechnung@muster-it.de" },
      "iban": "DE02120300000000202051"
    },
    "buyer": { "name": "Kunde AG", "country": "DE" },
    "paymentMeans": "58",
    "lines": [
      { "name": "Softwareentwicklung", "quantity": 32.5, "unit": "HUR", "price": 95.00, "net": 3087.50, "vat": 19, "vatCategory": "S" },
      { "name": "Lizenz Werkzeug XY", "quantity": 3, "unit": "H87", "price": 49.90, "net": 149.70, "vat": 19, "vatCategory": "S" }
    ],
    "vat": [
      { "category": "S", "rate": 19, "net": 3237.20, "vat": 615.07 }
    ],
    "totals": { "net": 3237.20, "vat": 615.07, "gross": 3852.27, "due": 3852.27 }
  },
  "messages": []
}
```

The real output puts every field on a line of its own.
