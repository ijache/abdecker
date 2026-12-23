# abdecker

E-invoices (XRechnung, ZUGFeRD, Factur-X) for Delphi and Free Pascal, with no dependencies
beyond the RTL.

**Ready-to-use programs** (viewer; CLI with REST server for Windows and Linux):
[abdecker.jache.de](https://abdecker.jache.de)

- **A library** for Delphi and FPC, no dependencies beyond the RTL
- **A command line tool** that offers every function from the shell
- **A web service** that offers every function as a REST API
- **Status:** 0.8.1. Tested against more than 300 invoices from public test corpora, on
  Windows and Linux, with Delphi and FPC.

## Features

- **Detect:** format and profile of an invoice (PDF or XML); extract the XML from a
  ZUGFeRD/Factur-X PDF
- **Read:** CII, UBL (invoice and credit note) and ZUGFeRD 1.0 into one common invoice
  model
- **Check:** plausibility according to EN 16931 and XRechnung 3.0, optionally with the
  status of every rule. Written for the recipient of the invoice: every finding comes with
  a text (English or German), a hint why it matters, and a group (tax, amounts, payment,
  public authorities, form, file). Requirements that apply only to public authorities count
  one level lower if the invoice evidently does not go to one. An EN 16931 invoice that is
  no XRechnung (ZUGFeRD/Factur-X, Peppol) is also checked as if it were one: would it pass
  as an XRechnung? (`--fail-on xrechnung` makes that decide the exit code)
- **Show:** the invoice as an HTML page; the payment like a transfer slip with a GiroCode
  for banking apps
- **Create:** an invoice from a simple JSON format with templates and placeholders, as CII
  ([documentation and JSON schema](docs/invoice-json/README.md))
- **Embed:** a CII or UBL invoice into an existing PDF (which makes it ZUGFeRD/Factur-X);
  remove the XML from the PDF again. A PDF that is not PDF/A can be lifted to PDF/A-3b on
  the way (`--pdfa`): no conversion, fonts and content stay; what would need more (fonts
  not embedded, CMYK, LZW ...) is refused with the reason
- **Attachments:** add them to the XML invoice and extract them (from XML and PDF)
- **Process further:** the invoice as plain JSON

Broken or malicious files are stopped early by fixed limits, about four times what real
invoices need: XML at most 32 levels deep, the own JSON 16; in PDF limited nesting,
reference chains and name trees; decoded streams at most 128 MB, all together 128 MB plus
eight times the file size (all values in `source/abdecker.util.pas`). The CLI reads input
up to 256 MB (`--max-size <MB>`), `serve` requests up to 50 MB.

## Layout

```text
source/     the library (uses abdecker is all you need)
cli/        command line tool and HTTP service; service-*.bat set it up as a Windows service
data/       check rules, their texts (English, German), code lists, OpenAPI description
            (source of generated code)
templates/  templates in the JSON invoice format
docs/       documentation of the JSON invoice format with JSON schema; API documentation
            of the library (docs/api/)
tests/      test runner, reference tests and reference results
tools/      fetch test data, generate code from data/, build the API documentation
```

## Build and test

Windows with Delphi 12: `build.bat`. With Free Pascal 3.2.2 (Linux, macOS, Windows 64 bit
from Git Bash): `sh build-fpc.sh`. Both put `abdecker` and `abdeckertests` into `bin/`.
In Lazarus: open `cli/abdeckercli.lpi` (build modes Release and Debug), output
`bin/abdecker`.

```text
sh tools/fetch-testdata.sh    (once, about 150 MB)
bin/abdeckertests             (--update accepts new corpus results as reference)
python tests/cli.py           (CLI reference; --update accepts)
python tests/serve.py         (server reference; --update accepts)
python tests/schema.py        (JSON schema; with the package jsonschema also the templates)
python tests/qr.py            (QR encoder against the package segno)
python tests/pdfa.py          (embed --pdfa; the results checked with veraPDF, if there)
```

`tests/pdfa.py` needs [veraPDF](https://verapdf.org) (Java) to check the lifted PDFs:
`VERAPDF=<path of its launcher>`, or `verapdf` on the PATH. Without it only the messages
are compared.

The references hold for all platforms and both compilers. With `ABDECKER_EXE=<path>` the
two reference tests check a build in another place.

Under FPC the unit `abdecker` sets the code page of the program to UTF-8 at startup
(`DefaultSystemCodePage`, as LazUTF8 does in Lazarus programs) and uses `cwstring` on Unix.

## Example

The [API documentation](https://abdecker.jache.de/doc/) describes all types and functions
of the unit `abdecker`. It is generated with PasDoc from `source/abdecker.pas`
(`sh tools/make-doc.sh`) and is also in `docs/api/`.

```pascal
uses abdecker;

var
  info: TEInvoiceInfo;
  msgs: TAbMessages;
begin
  if TAbdecker.Info('invoice.pdf', info, msgs) = abOK then begin
    Writeln(TAbdecker.ProfileName(info.Profile), ' ', info.InvoiceNumber);
  end;
end;

var
  inv: TEInvoice;
begin
  if TAbdecker.Load('invoice.xml', inv, msgs) = abOK then begin
    Writeln(inv.Seller.Name, ': ', inv.Totals.DuePayable.ToString, ' ', inv.Currency);
  end;
end;
```

```text
abdecker info invoice.pdf [--json]
abdecker extract invoice.pdf [-o invoice.xml]
abdecker check invoice.pdf [--json] [-v] [--fail-on warning,xrechnung]
abdecker embed letter.pdf invoice.xml -o invoice.pdf [--pdfa]
abdecker attachments invoice.xml [-o attachments]
abdecker attachments invoice.pdf --index 2 -o timesheet.pdf
abdecker detach invoice.xml --index 2 -o without-timesheet.xml
abdecker attach invoice.pdf timesheet.pdf -o invoice-with-timesheet.pdf
abdecker html invoice.pdf --open [--lang en] [--theme dark] [--blocks header,payment]
abdecker json invoice.pdf [-o invoice.json]
abdecker create templates/minimal.json --var today=2026-11-14 -o invoice.xml
abdecker serve [--port 8080]
curl --data-binary @invoice.pdf http://127.0.0.1:8080/check
(interface: http://127.0.0.1:8080/docs and /openapi.json)
```

## abdecker serve as a service

**Windows:** `abdecker service` sets the server up as a Windows service (start with Windows,
restart after a crash, running as Local Service, log in `%ProgramData%\abdecker\serve.log`).
A service must not run from a folder users can write to, so install abdecker for all users
(Program Files). The setup then puts `service-install.bat`, `service-uninstall.bat`,
`service-start.bat` and `service-stop.bat` next to the exe, to run with a right click,
"Run as administrator" (options of serve, such as another port, go into
`service-install.bat`). By hand, in a terminal opened as administrator:

```text
abdecker service install --port 8080
abdecker service status
abdecker service uninstall
```

**Linux:** with systemd, e.g. `/etc/systemd/system/abdecker.service`, then
`systemctl enable --now abdecker`:

```ini
[Unit]
Description=abdecker REST/JSON server for e-invoices
After=network.target

[Service]
ExecStart=/usr/local/bin/abdecker serve --port 8080
DynamicUser=yes
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

By default the server listens on 127.0.0.1 only and has neither authentication nor TLS. If
you need it on the network (`--host 0.0.0.0`), put it behind a reverse proxy.

## License

[MIT](LICENSE), for everything in this repository: library, tool, `serve`, invoice format,
templates, JSON schema and documentation.

What abdecker produces (XML, PDF, HTML, JSON) is yours, without license obligations. This
also holds where parts of abdecker are in it, such as the CSS of the HTML output or the
note on abdecker in the XML.

`check` does not replace an official validation (e.g. the KoSIT validator): no XSD
validation, no complete Schematron coverage.

## Support

abdecker is free and stays free. If you earn money or save fees with it, you can give
something back: [GitHub Sponsors](https://github.com/sponsors/ijache) or
[Ko-fi](https://ko-fi.com/ingojache).

## Contributing

Bug reports and pull requests are welcome; whether a pull request is accepted is my
decision, without commitment. Contributions are under MIT like everything here. Please send
example invoices only anonymized (no real names, addresses or IBANs).
