# Invoice format (JSON)

Create e-invoices without knowing XML, BT numbers or UNECE codes: you write the invoice as a
small JSON file, abdecker turns it into an XRechnung or a ZUGFeRD/Factur-X invoice
(EN 16931, syntax CII). Totals, the VAT breakdown and mandatory details such as the
specification identifier are added by abdecker.

```json
{
  "number": "2026-0815",
  "issueDate": "{{today}}",
  "period": { "start": "2026-10-01", "end": "2026-10-31" },
  "dueDate": "2026-11-28",
  "seller": {
    "name": "Muster IT GmbH", "street": "Musterstraße 1", "postcode": "12345", "city": "Musterstadt",
    "vatId": "DE123456788",
    "iban": "DE02120300000000202051"
  },
  "buyer": { "name": "Kunde AG", "street": "Industriestraße 99", "postcode": "54321", "city": "Großstadt" },
  "lines": [
    { "name": "Softwareentwicklung", "quantity": 32.5, "unit": "hour", "price": 95.00, "vat": 19 }
  ]
}
```

This documentation consists of:

- [Fields](fields.md): every field with its meaning, default and EN 16931 term, and what
  each case requires
- [Output of `json`](output.md): the other direction, an existing invoice as JSON, and where
  it differs from the format
- [invoice.schema.json](invoice.schema.json): JSON schema for editors

## Quick start

1. Copy a suitable [template](#templates) from `templates/` and fill it in
2. Create:

   ```sh
   abdecker create invoice.json -o invoice.xml
   ```

   The result is a CII file. As it is, it is an XRechnung (with `"profile": "xrechnung"`)
   or an EN 16931 invoice to be sent as XML

3. For ZUGFeRD/Factur-X, embed the XML file into the PDF of the invoice:

   ```sh
   abdecker embed invoice.pdf invoice.xml -o invoice-zugferd.pdf
   ```

The same through the server (`abdecker serve`):

```sh
curl --data-binary @invoice.json -H "Content-Type: application/json" \
  "http://127.0.0.1:8080/create?nr=2026-0815" -o invoice.xml
```

The answer is the XML. Findings of the check are in the header `X-Abdecker-Messages`;
errors in the format itself give status 422 with a JSON list of the errors.

## Templates

Instead of one file with all fields there is one complete invoice per case. All except
`minimal` are **strict**: they meet XRechnung 3.0 including the Peppol rules, even when
created as EN 16931 (ZUGFeRD/Factur-X). Copy one of them and you have an invoice every
recipient accepts.

| Template | Case | What it shows |
| --- | --- | --- |
| [minimal](../../templates/minimal.json) | B2B, 19 %, shortest form | mandatory fields for EN 16931; invoice date `{{today}}`; not strict (no buyer reference, no electronic addresses) |
| [xrechnung](../../templates/xrechnung.json) | public authority | `"profile": "xrechnung"`, Leitweg-ID as `buyerReference` and as electronic address of the buyer |
| [reverse-charge](../../templates/reverse-charge.json) | service to a business in another EU country | `"vatMode": "reverse-charge"`, `buyer.vatId`, `buyer.country`; no `vat` on the lines |
| [small-business](../../templates/small-business.json) | small business (§ 19 UStG) | `"vatMode": "small-business"`, tax number instead of VAT ID, `deliveryDate` instead of `period` |
| [cash-discount](../../templates/cash-discount.json) | cash discount (Skonto) | `cashDiscount` in addition to `paymentTerms` |
| [correction](../../templates/correction.json) | corrected invoice | `"type": "correction"` with **positive** amounts, `precedingInvoice`; without IBAN: offset |
| [paid](../../templates/paid.json) | already paid, e.g. cash at the counter | `"paidBy": "cash"`; no IBAN, no due date |

## Basic rules

- **Plain JSON** in UTF-8 (BOM allowed): no comments, no comma after the last element.
  Every template works as it is
- **Field names** in English camelCase. Unknown and duplicate fields are errors, so typos
  (`isueDate`) show up at once
- **Numbers** (quantities, prices, rates) as a JSON number or as a string: `95.00` and
  `"95.00"` are the same. abdecker reads them as text, without floating point, and
  calculates exactly. Point as decimal separator, no exponent, no thousands separators
- **Dates** always `YYYY-MM-DD`, and it must be a real calendar date
- **What is missing** is optional or has a default:

  | Field | Default |
  | --- | --- |
  | `profile` | `"en16931"` (ZUGFeRD/Factur-X EN 16931) |
  | `type` | `"invoice"` (invoice, 380) |
  | `issueDate` | today |
  | `currency` | `"EUR"` |
  | `seller.country`, `buyer.country` | `"DE"` |
  | `vatMode` | `"standard"` (VAT rate per line) |

### What abdecker adds

The JSON holds only what only the seller can know. abdecker adds:

- line numbers 1, 2, 3 …
- line amount: quantity × price, rounded to two decimals (half away from zero)
- VAT breakdown per rate: sum of the line amounts, VAT on it rounded
- totals: net total, VAT, gross total, amount due. If you send `totals` along (say from an
  ERP system), they are checked; if they differ, no invoice is created. The VAT per rate
  and what is already paid you can set yourself (`vat`, `totals.prepaid`; see
  [fields](fields.md#vat-amounts-vat))
- payment means: credit transfer (58) if `seller.iban` is given; for a correction without
  IBAN, offset (97); for an invoice already paid as `paidBy` says (cash, card, PayPal,
  payment in advance; see [fields](fields.md#payment))
- VAT category per line; for reverse charge and small businesses also the exemption reason
  (text, for reverse charge also the code `VATEX-EU-AE`)
- the specification identifier matching the profile, and the Peppol business process
- for a cash discount, the line `#SKONTO#TAGE=n#PROZENT=n.nn#` that XRechnung requires

Amounts in the XML have two decimals; quantities, prices and rates appear there as they are
in the JSON.

## Placeholders

Any string value may contain `{{name}}`. abdecker replaces the placeholder when creating
the invoice, nothing more (no conditions, no loops). This turns a template into a recurring
invoice:

```json
{
  "number": "{{nr}}",
  "issueDate": "{{today}}",
  "period": { "start": "{{prevMonthStart}}", "end": "{{prevMonthEnd}}" },
  "dueDate": "{{today+14}}",
  "lines": [
    { "name": "Beratung", "quantity": "{{hours}}", "unit": "hour", "price": 95.00, "vat": 19 }
  ]
}
```

Numbers may be written as a string for this (`"quantity": "{{hours}}"`); they are read as
text anyway.

**Built in**, relative to "today": the system date, or the date from `--today YYYY-MM-DD`
(server: `?today=YYYY-MM-DD`). All built-in placeholders and the default invoice date
follow this one date:

| Placeholder | Value |
| --- | --- |
| `{{today}}` | today |
| `{{today+N}}` | today plus N days, e.g. `{{today+14}}` |
| `{{prevMonthStart}}` | first day of the previous month |
| `{{prevMonthEnd}}` | last day of the previous month |

**Own values** are given when creating:

```sh
abdecker create invoice.json --vars values.json --var nr=2026-0815 -o invoice.xml
```

- `--var name=value` one at a time, as often as needed
- `--vars file.json` from a JSON object: strings and numbers at the top level, everything
  else is skipped, e.g. `{ "nr": "2026-0815", "hours": 7.5 }`
- on the server every query parameter is a value: `POST /create?nr=2026-0815&hours=7.5`
- precedence: `--var` before `--vars`. The names of the built-in placeholders are not
  allowed as own values (error); the date is set with `--today`

A placeholder without a value is an error, with line and column. The replacement happens
in the parsed value, not in the raw text: quotes or backslashes in a value cannot break the
JSON.

## Check and error messages

Creating runs in two stages:

1. **Read the format.** Errors in the JSON itself prevent the invoice: what cannot become
   an invoice at all (broken JSON, unknown fields, wrong types, unknown placeholders).
   abdecker reports all of them at once, not just the first, each with line, column and
   path of the field:

   ```text
   [Error] JSON-FIELD: line 3, column 3: isueDate: unknown field
   [Error] JSON-VALUE: line 9, column 39: lines[1].quantity: "1,5" is not a number (digits with "." as decimal point)
   [Error] JSON-VALUE: line 4, column 14: dueDate: "2026-13-01" is not a date (YYYY-MM-DD)
   ```

   A field that is missing is no error of the format but of the invoice: the check
   reports it (a line without quantity: BR-22, without the buyer's name: BR-07). Only
   what the format cannot do without is required here, such as the objects `seller`,
   `buyer` and `lines`

   `create` then ends with exit code 1 and no output file; the server answers with 422.
   With a value that is no number or no date (`JSON-VALUE`, as `"1,5"` and `"2026-13-01"`
   above) the check runs all the same, without that value, and its findings come along:
   one typo does not hide the rest

2. **Check the invoice.** The finished XML goes through the check of abdecker (as
   `abdecker check`): EN 16931 and, with the profile `xrechnung`, the XRechnung and Peppol
   rules. The XML is written even with findings; `create` ends with exit code 1 on errors
   (with `--fail-on warning` also on warnings; with `--fail-on xrechnung` also if an
   EN 16931 invoice would not pass as an XRechnung). The server returns the XML with status 200
   and the findings in the header `X-Abdecker-Messages`

   ```text
   [Error] BR-DE-15: XRechnung: buyer reference (BT-10, Leitweg-ID) is missing. (JSON: buyerReference)
   Saved as invoice.xml
   Check: 1 error(s), 0 warning(s)
   ```

   In brackets the fields of the format the finding is about, from its business terms
   (BT-10 is `buyerReference`, see the column BT/BG in [fields.md](fields.md)). Terms
   that abdecker calculates itself, such as the line amount (BT-131), have no field.

In the JSON of the server (body of 422, header `X-Abdecker-Messages`) every message
carries, where known, `fields` (the business terms) and `paths` (the fields of the
format), findings also `detail` (where, or which values):

```json
{"severity": "error", "level": "error", "code": "JSON-VALUE", "origin": "file", "group": "file",
 "text": "line 9, column 39: lines[1].quantity: \"1,5\" is not a number (digits with \".\" as decimal point)",
 "fields": ["BT-129"], "paths": ["lines[1].quantity"]}
{"severity": "error", "level": "error", "code": "BR-CL-23", "origin": "official", "group": "form",
 "text": "Unit of measure code is not in the code list (UN/ECE Rec. 20/21). [line 1: QQQ]",
 "detail": "line 1: QQQ", "fields": ["BT-130"], "paths": ["lines[1].unit"]}
```

Lines count from 1, as abdecker numbers them. The table behind it is
[data/fields.txt](../../data/fields.txt).

The codes of the first stage:

| Code | Meaning |
| --- | --- |
| `JSON-SYNTAX` | not valid JSON (line and column in the message) |
| `JSON-TYPE` | wrong type, e.g. a number where a string must be |
| `JSON-FIELD` | unknown field, or a field not allowed in this case (`vat` with reverse charge) |
| `JSON-DUPLICATE` | field given twice |
| `JSON-MISSING` | a field the format cannot do without is missing (`seller`, `buyer`, `lines`, `scheme` and `id` of an address ...); missing contents of the invoice are for the check |
| `JSON-VALUE` | invalid value: not a number, not a date (the check still runs, see above), unknown value for `profile`, `type`, `vatMode` |
| `JSON-PLACEHOLDER` | placeholder without a value, or `{{` without `}}` |
| `JSON-ATTACHMENT` | attachment unreadable, empty, duplicate, or file type not allowed |
| `JSON-TOTALS` | a total sent along differs from the calculated one |
| `JSON-VAT` | a VAT amount sent along differs by 1.00 or more, or its rate is in no line; as info: an amount taken as given |
| `JSON-OPTION` | invalid option in the call (variable without `name=`, invalid "today") |

## Editor support

[invoice.schema.json](invoice.schema.json) describes the format as JSON schema (draft 7).
An editor that knows JSON schema completes field names and values with it, shows the
explanations on hover and marks typos and missing mandatory fields.

In VS Code for instance in the settings (`settings.json`), for all files in a folder
`invoices`:

```json
"json.schemas": [
  {
    "fileMatch": ["invoices/*.json"],
    "url": "./docs/invoice-json/invoice.schema.json"
  }
]
```

A field `"$schema"` in the invoice itself does not work: abdecker rejects it as an unknown
field.

The schema knows the format and the most important mandatory fields per profile and case.
It does not know everything: whether a date exists in the calendar, whether an IBAN is
right, whether the totals add up. What counts is what `abdecker create` reports.

## In your own programs

The library reads the format with `TAbdecker.InvoiceFromJson` into the invoice model and
writes it with `TAbdecker.WriteCII` as CII, including the check:

```pascal
var
  opt: TAbJsonOptions;
  inv: TEInvoice;
  msgs: TAbMessages;
  rep: TAbCheckReport;
  xml: TBytes;
begin
  opt := Default(TAbJsonOptions);  // Today = system date, no variables, no files
  if TAbdecker.InvoiceFromJson(json, opt, inv, msgs) <> abOK then exit;  // format errors in msgs
  if TAbdecker.WriteCII(inv, xml, rep) <> abOK then exit;
  // xml is the invoice; rep.Messages the findings of the check, rep.Failed on errors.
  // An error in msgs (a value that is no number or date): the findings are complete,
  // but the invoice is not to be used
end;
```

`TAbJsonOptions` has three fields: `Today` (`YYYY-MM-DD`, the date for all built-in
placeholders and the default invoice date, empty = system date), `Vars` (values as
`'name=value'`; the names of the built-in placeholders are not allowed) and `BaseDir`
(folder for attachments given as `"file"`; empty = such attachments are not allowed).
