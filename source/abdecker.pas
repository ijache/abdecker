{ SPDX-License-Identifier: MIT
  Copyright (c) 2026 Ingo Jache }

{ abdecker - e-invoices (XRechnung, ZUGFeRD, Factur-X) for Delphi and FPC

  This unit is the whole public API: types and the class TAbdecker.
  The other units are internal building blocks:
  @preformatted(
    abdecker.util   helpers (messages, UTF-8, byte search, base64, files)
    abdecker.xml    minimal XML reader
    abdecker.pdf    PDF reader and stream filters
    abdecker.zlib   zlib compression (System.ZLib or paszlib, kept in one unit)
    abdecker.read   format detection, model reader, dispatch to the syntaxes
    abdecker.cii    CII and ZUGFeRD 1.0 -> TEInvoice, TEInvoice -> CII
    abdecker.ubl    UBL -> TEInvoice
    abdecker.check  plausibility check (EN 16931, XRechnung)
    abdecker.embed  embed an invoice into a PDF, or remove it (incremental update)
    abdecker.pdfa   lift a PDF to PDF/A-3b while embedding (no conversion)
    abdecker.attach add supporting documents (BG-24) to an invoice XML, or remove one
    abdecker.html   invoice as an HTML page
    abdecker.payment what is to be paid, the GiroCode text
    abdecker.qr     QR code encoder (byte mode, level M), SVG
    abdecker.json   results as JSON (common format of --json and serve), JSON reader
    abdecker.format the own invoice format (JSON) <-> TEInvoice
  )

  Design rules:
  @preformatted(
  - RTL only, no exceptions leave the public API (result code + messages)
  - no mutable global state; everything lives in records on the stack
  - the public API is a class with static class functions (no instance)
  - conservative language subset so that FPC (mode delphi) can follow
  ) }
unit abdecker;

{$IFDEF FPC}
  {$MODE DELPHI}
  {$H+}
{$ENDIF}

interface

uses
{$IFDEF FPC}
  SysUtils, Classes;
{$ELSE}
  System.SysUtils, System.Classes;
{$ENDIF}

const
  { The version of abdecker }
  AbdeckerVersion = '0.8.1';
  { The author of abdecker }
  AbdeckerAuthor = 'Ingo Jache';
  { The source code repository }
  AbdeckerRepo = 'https://github.com/ijache/abdecker';
  { The project page }
  AbdeckerHome = 'https://abdecker.jache.de';

  { The blocks of the HTML page (ToHtml), in their default order }
  AbHtmlBlocks = 'header,check,parties,details,delivery,lines,totals,payment,notes,documents,technical,footer';

  { The groups of the findings of the check (TAbdecker.MessageGroup), in the
    order of the report; what they are about, for the recipient:
    @preformatted(
      tax        mandatory details under § 14 UStG (input tax deduction)
      amounts    the invoice does not add up
      payment    account, means of payment
      authority  requirements only for invoices to public authorities
      form       other requirements of the standard
      file       PDF/A, metadata, file structure
    ) }
  AbGroups: array[0..5] of string = ('tax', 'amounts', 'payment', 'authority', 'form', 'file');

type
  { The result of an operation: whether it worked. What was noticed on the
    way is in the messages (TAbMessages). }
  TAbResult = (
    abOK,             //< success
    abNoInvoice,      //< readable, but no e-invoice inside
    abUnknownFormat,  //< neither PDF nor a known XML invoice format
    abFileError,      //< file could not be read or written
    abBrokenPDF,      //< PDF structure not readable
    abBrokenXML,      //< XML not well-formed
    abEncrypted,      //< encrypted PDF (not supported)
    abUnsupported,    //< operation not supported for this input
    abInvalidData,    //< invoice data (own JSON format) broken or incomplete
    abInternalError); //< bug - please report

  { The severity of a message }
  TAbSeverity = (
    abInfo,      //< for information; does not count as a problem
    abWarning,   //< something is unusual or should be different
    abError);    //< a rule is violated, or the file is not usable

  { Where a message comes from:
    aboFile     - reading the file (PDF structure, XMP, numbers ...)
    aboOfficial - a rule of an official rule set (EN 16931, XRechnung, Peppol),
                  applied where that rule set applies
    aboExtra    - an additional check of abdecker that no official rule set
                  demands (own AB-* rules, or an official rule applied beyond
                  its rule set, e.g. PEPPOL-EN16931-R120 on a ZUGFeRD invoice) }
  TAbOrigin = (aboFile, aboOfficial, aboExtra);

  { A list of strings }
  TAbStrings = array of string;

  { A message: a finding of the check, or something noticed while reading or
    writing a file }
  TAbMessage = record
    Severity: TAbSeverity;  //< as the rule set says (see Relaxed)
    Code: string;   //< stable identifier, e.g. 'PDF-XREF' or 'BR-CO-10'
    Text: string;   //< human readable (English); findings: with the Detail in [ ]
    Origin: TAbOrigin;      //< reading the file, an official rule, or an extra check
    { findings: where, or which values, e.g. 'line 3' or 'BT-112 = 100.00,
      expected 119.00' (technical, English); '' = none }
    Detail: string;
    { the values in Text, for the text in another language (MessageText) }
    Args: TAbStrings;
    { The rule is a requirement only for invoices to public authorities
      (group 'authority'), and the invoice evidently does not go to one
      (TAbCheckReport.ToAuthority): the finding counts one level lower, see
      Level. Severity stays as the rule set says. }
    Relaxed: Boolean;
    { The business terms the message is about, e.g. 'BT-31', the one to
      correct first. Findings: those of the rule (data/rules.txt), or the one
      concerned where the check knows it (the seller's country, not the
      buyer's). Format errors of InvoiceFromJson: those of the field. Empty if
      unknown. }
    Fields: TAbStrings;
    { the invoice line the message is about: 1 = TEInvoice.Lines[0]; 0 = none }
    Line: Integer;
    { Where in the invoice format of abdecker (JSON), e.g. 'lines[2].vat'
      (counted from 1, like the line numbers): format errors of InvoiceFromJson, and findings after
      AddJsonPaths. Empty = none. }
    Paths: TAbStrings;
    { the severity for the recipient: Severity, one level lower if Relaxed }
    function Level: TAbSeverity;
  end;
  { A list of messages }
  TAbMessages = array of TAbMessage;

  { Decimal number without floating point: Value / 10^Scale. Read directly
    from the text, so '12.50' stays 12.50 (Value 1250, Scale 2). An absent
    field (Present = False, e.g. from Default()) counts as zero in arithmetic.
    Results are invalid on overflow; invalid operands give invalid results. }
  TAbDecimal = record
    Value: Int64;       //< the digits as an integer
    Scale: Integer;     //< digits after the decimal point (0..18)
    Present: Boolean;   //< the field was given (non-empty text)
    Valid: Boolean;     //< well-formed number, no overflow (only meaningful if Present)
    Text: string;       //< original text (trimmed), only set by Parse
    { The number in s, e.g. '12.50' or '-3'; '' gives an absent number,
      anything else that is no number an invalid one }
    class function Parse(const s: string): TAbDecimal; static;
    { The number v / 10^AScale }
    class function FromInt(v: Int64; AScale: Integer = 0): TAbDecimal; static;
    function ToString: string;   //< '' if absent, original text if invalid
    function IsZero: Boolean;    //< zero or absent
    function Sign: Integer;      //< -1, 0, 1
    function Add(const b: TAbDecimal): TAbDecimal;  //< exact
    function Sub(const b: TAbDecimal): TAbDecimal;  //< exact
    function Mul(const b: TAbDecimal): TAbDecimal;  //< exact
    { The quotient, rounded half away from zero to Digits decimals; invalid
      if b is zero }
    function Divide(const b: TAbDecimal; Digits: Integer): TAbDecimal;
    function Rounded(Digits: Integer): TAbDecimal;  //< half away from zero
    function Normalized: TAbDecimal;                //< trailing zeros removed
    function Compare(const b: TAbDecimal): Integer; //< -1, 0, 1
    function Equals(const b: TAbDecimal): Boolean;  //< same value, whatever the scale
    function IsUsable: Boolean;  //< absent or valid: can take part in calculations
  end;

  { How the invoice came: as an XML file or inside a PDF (ZUGFeRD/Factur-X) }
  TEInvoiceContainer = (
    eicontUnknown,  //< neither PDF nor XML
    eicontXML,      //< an XML file
    eicontPDF);     //< a PDF, with or without an embedded invoice

  { The XML syntax of the invoice }
  TEInvoiceSyntax = (
    eisynUnknown,        //< no known invoice syntax
    eisynCII,            //< UN/CEFACT Cross Industry Invoice (ZUGFeRD 2, Factur-X, XRechnung CII)
    eisynUBLInvoice,     //< OASIS UBL 2.1, Invoice
    eisynUBLCreditNote,  //< OASIS UBL 2.1, CreditNote
    eisynZUGFeRD1);      //< ZUGFeRD 1.0 (CrossIndustryDocument)

  { The profile of the invoice, from the specification identifier (BT-24) }
  TEInvoiceProfile = (
    eiprofUnknown,    //< no or an unknown specification identifier
    eiprofMinimum,    //< ZUGFeRD/Factur-X MINIMUM: no e-invoice under § 14 UStG
    eiprofBasicWL,    //< ZUGFeRD/Factur-X BASIC WL (without lines): no e-invoice under § 14 UStG
    eiprofBasic,      //< ZUGFeRD/Factur-X BASIC
    eiprofComfort,    //< ZUGFeRD 1.0 COMFORT
    eiprofEN16931,    //< EN 16931, also the ZUGFeRD 2/Factur-X profile EN 16931
    eiprofExtended,   //< ZUGFeRD/Factur-X EXTENDED
    eiprofXRechnung,  //< XRechnung (version in TEInvoiceInfo.XRechnungVersion)
    eiprofPeppol);    //< Peppol BIS Billing 3.0

  { A file embedded in a PDF, without its content (see TEInvoiceFile for
    the content) }
  TEInvoiceAttachment = record
    Name: string;          //< file name (PDF /UF or /F)
    Description: string;   //< PDF /Desc
    MimeType: string;      //< PDF /Subtype, e.g. 'text/xml'
    Relationship: string;  //< AFRelationship (Alternative, Data, Source, ...)
    Size: Int64;           //< size in bytes as the PDF states it; -1 = unknown
    InAF: Boolean;         //< listed in the catalog's /AF array (PDF/A-3)
  end;
  TEInvoiceAttachments = array of TEInvoiceAttachment;

  { What a file is, as TAbdecker.Info finds it without reading the whole
    invoice: container, syntax and profile; for a PDF its version, the PDF/A
    and ZUGFeRD/Factur-X metadata (XMP) and the embedded files; and the key
    facts of the invoice. Fields that do not apply stay empty. }
  TEInvoiceInfo = record
    Container: TEInvoiceContainer;  //< XML or PDF
    Syntax: TEInvoiceSyntax;        //< CII, UBL, ZUGFeRD 1.0
    Profile: TEInvoiceProfile;      //< from GuidelineID
    GuidelineID: string;        //< BT-24 specification identifier
    XRechnungVersion: string;   //< e.g. '3.0' if Profile = eiprofXRechnung
    PDFVersion: string;         //< PDF only: PDF version, e.g. '1.7'
    PDFAPart: string;           //< PDF only: PDF/A part from the XMP, e.g. '3'
    PDFAConformance: string;    //< PDF only: PDF/A conformance from the XMP, e.g. 'B'
    XMPDocumentType: string;    //< PDF only: ZUGFeRD/Factur-X document type from the XMP, e.g. 'INVOICE'
    XMPDocumentFileName: string;  //< PDF only: name of the invoice file according to the XMP
    XMPVersion: string;         //< PDF only: ZUGFeRD/Factur-X version from the XMP, e.g. '1.0'
    XMPConformanceLevel: string;  //< PDF only: profile according to the XMP, e.g. 'EN 16931'
    InvoiceFileName: string;    //< PDF only: name of the embedded invoice XML
    Attachments: TEInvoiceAttachments;  //< PDF only: all embedded files, the invoice XML included
    InvoiceNumber: string;      //< key fact: BT-1
    IssueDate: string;          //< key fact: BT-2, YYYY-MM-DD where possible
    TypeCode: string;           //< key fact: BT-3
    Currency: string;           //< key fact: BT-5
    SellerName: string;         //< key fact: BT-27
    BuyerName: string;          //< key fact: BT-44
    GrandTotal: string;         //< key fact: BT-112
    DuePayable: string;         //< key fact: BT-115
  end;

  { ---- Invoice model (EN 16931). Comments name the business terms. ---- }

  { An identifier with its scheme: a GLN with scheme '0088', for example, or
    an electronic address with scheme 'EM' for email }
  TEInvoiceID = record
    Value: string;              //< the identifier itself
    Scheme: string;             //< scheme identifier, e.g. '0088' or 'EM'; '' = none
  end;
  TEInvoiceIDs = array of TEInvoiceID;

  { A postal address: of the seller (BG-5), buyer (BG-8), tax representative
    (BG-12) or the place of delivery (BG-15). The business terms are given
    in this order. }
  TEInvoiceAddress = record
    Line1: string;              //< BT-35 / BT-50 / BT-64 / BT-75
    Line2: string;              //< BT-36 / BT-51 / BT-65 / BT-76
    Line3: string;              //< BT-162 / BT-163 / BT-164 / BT-165
    City: string;               //< BT-37 / BT-52 / BT-66 / BT-77
    PostCode: string;           //< BT-38 / BT-53 / BT-67 / BT-78
    Subdivision: string;        //< BT-39 / BT-54 / BT-68 / BT-79
    Country: string;            //< BT-40 / BT-55 / BT-69 / BT-80 (ISO 3166-1 alpha-2)
  end;

  { A contact: of the seller (BG-6) or the buyer (BG-9), in this order }
  TEInvoiceContact = record
    Name: string;               //< BT-41 / BT-56
    Phone: string;              //< BT-42 / BT-57
    Email: string;              //< BT-43 / BT-58
  end;

  { A party: seller (BG-4), buyer (BG-7), payee (BG-10) or tax representative
    (BG-11). The business terms are given in this order; not every party has
    every field. }
  TEInvoiceParty = record
    Name: string;               //< BT-27 / BT-44 / BT-59 / BT-62
    TradingName: string;        //< BT-28 / BT-45
    IDs: TEInvoiceIDs;          //< BT-29 / BT-46 / BT-60
    LegalID: TEInvoiceID;       //< BT-30 / BT-47 / BT-61
    VATID: string;              //< BT-31 / BT-48 / BT-63
    TaxNumber: string;          //< BT-32 (seller tax registration, e.g. German Steuernummer)
    LegalInfo: string;          //< BT-33
    ElectronicAddress: TEInvoiceID;  //< BT-34 / BT-49
    Address: TEInvoiceAddress;  //< BG-5 / BG-8 / BG-12
    Contact: TEInvoiceContact;  //< BG-6 / BG-9
  end;

  { Delivery information (BG-13) }
  TEInvoiceDelivery = record
    PartyName: string;          //< BT-70
    LocationID: TEInvoiceID;    //< BT-71
    Date: string;               //< BT-72
    Address: TEInvoiceAddress;  //< BG-15
  end;

  { An invoice note (BG-1) }
  TEInvoiceNote = record
    SubjectCode: string;        //< BT-21 (UNTDID 4451)
    Text: string;               //< BT-22
  end;
  TEInvoiceNotes = array of TEInvoiceNote;

  { A preceding invoice reference (BG-3) }
  TEInvoiceReference = record
    Number: string;             //< BT-25
    Date: string;               //< BT-26
  end;
  TEInvoiceReferences = array of TEInvoiceReference;

  { An account for credit transfer (BG-17) }
  TEInvoiceAccount = record
    IBAN: string;               //< BT-84 (IBAN or other account identifier)
    Name: string;               //< BT-85
    BIC: string;                //< BT-86
  end;
  TEInvoiceAccounts = array of TEInvoiceAccount;

  { Payment instructions (BG-16) with credit transfer (BG-17), payment card
    (BG-18) and direct debit (BG-19) }
  TEInvoicePayment = record
    MeansCode: string;          //< BT-81 (of the first payment means; UNTDID 4461, e.g. '58' SEPA credit transfer)
    MeansCodes: TAbStrings;     //< codes of all payment means elements in the XML (normally one)
    MeansText: string;          //< BT-82
    RemittanceInfo: string;     //< BT-83
    Accounts: TEInvoiceAccounts;  //< BG-17
    CardNumber: string;         //< BT-87
    CardHolder: string;         //< BT-88
    MandateID: string;          //< BT-89
    CreditorID: string;         //< BT-90
    DebitedAccount: string;     //< BT-91
  end;

  { An allowance or a charge. Document level: allowance BG-20 / charge BG-21;
    line level: allowance BG-27 / charge BG-28. The business terms are given
    in this order. }
  TEInvoiceAllowanceCharge = record
    IsCharge: Boolean;          //< charge (True) or allowance (False)
    Amount: TAbDecimal;         //< BT-92 / BT-99 / BT-136 / BT-141
    BaseAmount: TAbDecimal;     //< BT-93 / BT-100 / BT-137 / BT-142
    Percent: TAbDecimal;        //< BT-94 / BT-101 / BT-138 / BT-143
    TaxCategory: string;        //< BT-95 / BT-102 (document level only)
    TaxRate: TAbDecimal;        //< BT-96 / BT-103 (document level only)
    Reason: string;             //< BT-97 / BT-104 / BT-139 / BT-144
    ReasonCode: string;         //< BT-98 / BT-105 / BT-140 / BT-145
  end;
  TEInvoiceAllowanceCharges = array of TEInvoiceAllowanceCharge;

  { Document totals (BG-22) }
  TEInvoiceTotals = record
    LineTotal: TAbDecimal;      //< BT-106
    AllowanceTotal: TAbDecimal; //< BT-107
    ChargeTotal: TAbDecimal;    //< BT-108
    TaxExclusive: TAbDecimal;   //< BT-109
    TaxTotal: TAbDecimal;       //< BT-110
    TaxTotalTaxCurrency: TAbDecimal;  //< BT-111
    TaxInclusive: TAbDecimal;   //< BT-112
    Prepaid: TAbDecimal;        //< BT-113
    Rounding: TAbDecimal;       //< BT-114
    DuePayable: TAbDecimal;     //< BT-115
  end;

  { One entry of the VAT breakdown (BG-23) }
  TEInvoiceTax = record
    TaxableAmount: TAbDecimal;  //< BT-116
    TaxAmount: TAbDecimal;      //< BT-117
    Category: string;           //< BT-118 (UNTDID 5305, e.g. 'S', 'AE')
    Rate: TAbDecimal;           //< BT-119
    ExemptionReason: string;    //< BT-120
    ExemptionReasonCode: string;  //< BT-121 (VATEX)
  end;
  TEInvoiceTaxes = array of TEInvoiceTax;

  { An additional supporting document (BG-24): embedded (Content) or
    external (URI) }
  TEInvoiceDocument = record
    ID: string;                 //< BT-122
    Description: string;        //< BT-123
    URI: string;                //< BT-124
    Content: TBytes;            //< BT-125 (decoded)
    MimeType: string;           //< BT-125-1
    FileName: string;           //< BT-125-2
  end;
  TEInvoiceDocuments = array of TEInvoiceDocument;

  { Where a TEInvoiceFile comes from }
  TEInvoiceFileSource = (
    eisrcPDF,       //< embedded in the PDF
    eisrcInvoice);  //< a supporting document of the invoice (BG-24)

  { A file that comes with the invoice, with its content: an embedded file of
    the PDF (eisrcPDF, including the invoice XML itself) or a supporting
    document of the invoice (eisrcInvoice, BG-24). }
  TEInvoiceFile = record
    Source: TEInvoiceFileSource;  //< PDF or invoice (BG-24)
    Name: string;           //< file name as given: PDF /UF or /F; BG-24 BT-125-2 (may be empty)
    Description: string;    //< PDF /Desc; BG-24 BT-123
    MimeType: string;       //< PDF /Subtype; BG-24 BT-125-1
    Relationship: string;   //< PDF AFRelationship
    ID: string;             //< BG-24 BT-122
    URI: string;            //< BG-24 BT-124: external document, no content
    IsInvoice: Boolean;     //< PDF: this embedded file is the invoice XML
    Content: TBytes;        //< empty for external documents or unreadable streams
  end;
  TEInvoiceFiles = array of TEInvoiceFile;

  { An item attribute (BG-32) }
  TEInvoiceItemAttribute = record
    Name: string;               //< BT-160
    Value: string;              //< BT-161
  end;
  TEInvoiceItemAttributes = array of TEInvoiceItemAttribute;

  { An invoice line (BG-25), with price details (BG-29), VAT information
    (BG-30) and item information (BG-31) }
  TEInvoiceLine = record
    ID: string;                 //< BT-126
    ParentID: string;           //< sub-line (XRechnung extension): ID of the parent line; '' = none
    Note: string;               //< BT-127
    ObjectID: TEInvoiceID;      //< BT-128
    Quantity: TAbDecimal;       //< BT-129
    UnitCode: string;           //< BT-130 (UN/ECE Rec. 20, e.g. 'HUR' hour)
    NetAmount: TAbDecimal;      //< BT-131
    OrderLineRef: string;       //< BT-132
    AccountingRef: string;      //< BT-133
    PeriodStart: string;        //< BT-134
    PeriodEnd: string;          //< BT-135
    AllowancesCharges: TEInvoiceAllowanceCharges;  //< BG-27, BG-28
    NetPrice: TAbDecimal;       //< BT-146
    PriceDiscount: TAbDecimal;  //< BT-147
    GrossPrice: TAbDecimal;     //< BT-148
    BaseQuantity: TAbDecimal;   //< BT-149
    BaseQuantityUnit: string;   //< BT-150
    TaxCategory: string;        //< BT-151
    TaxRate: TAbDecimal;        //< BT-152
    ItemName: string;           //< BT-153
    ItemDescription: string;    //< BT-154
    SellerItemID: string;       //< BT-155
    BuyerItemID: string;        //< BT-156
    StandardItemID: TEInvoiceID;    //< BT-157
    Classifications: TEInvoiceIDs;  //< BT-158
    OriginCountry: string;      //< BT-159
    Attributes: TEInvoiceItemAttributes;  //< BG-32
  end;
  TEInvoiceLines = array of TEInvoiceLine;

  { An invoice: the semantic model of EN 16931, the same for every syntax
    (CII, UBL, ZUGFeRD 1.0). TAbdecker.Load fills it, TAbdecker.WriteCII
    writes it, TAbdecker.InvoiceFromJson makes it from the own JSON format.
    Load keeps everything as in the invoice: texts as given, dates as
    YYYY-MM-DD where possible, amounts as TAbDecimal with their decimals;
    nothing is calculated or filled in. }
  TEInvoice = record
    Info: TEInvoiceInfo;        //< container, syntax, profile, PDF facts
    Number: string;             //< BT-1
    IssueDate: string;          //< BT-2 (dates as YYYY-MM-DD where possible)
    TypeCode: string;           //< BT-3 (UNTDID 1001, e.g. '380' invoice, '381' credit note)
    Currency: string;           //< BT-5
    TaxCurrency: string;        //< BT-6
    TaxPointDate: string;       //< BT-7
    TaxPointDateCode: string;   //< BT-8 (UNTDID 2005: 3, 35, 432)
    DueDate: string;            //< BT-9
    BuyerReference: string;     //< BT-10 (Leitweg-ID)
    ProjectRef: string;         //< BT-11
    ContractRef: string;        //< BT-12
    OrderRef: string;           //< BT-13
    SalesOrderRef: string;      //< BT-14
    ReceivingAdviceRef: string; //< BT-15
    DespatchAdviceRef: string;  //< BT-16
    TenderRef: string;          //< BT-17
    InvoicedObject: TEInvoiceID;  //< BT-18
    AccountingRef: string;      //< BT-19
    PaymentTerms: string;       //< BT-20 (untrimmed: line breaks matter for XRechnung Skonto)
    Notes: TEInvoiceNotes;      //< BG-1
    BusinessProcess: string;    //< BT-23
    Specification: string;      //< BT-24
    PrecedingInvoices: TEInvoiceReferences;  //< BG-3
    Seller: TEInvoiceParty;     //< BG-4
    Buyer: TEInvoiceParty;      //< BG-7
    Payee: TEInvoiceParty;      //< BG-10
    TaxRepresentative: TEInvoiceParty;  //< BG-11
    Delivery: TEInvoiceDelivery;  //< BG-13
    PeriodStart: string;        //< BT-73
    PeriodEnd: string;          //< BT-74
    Payment: TEInvoicePayment;  //< BG-16
    AllowancesCharges: TEInvoiceAllowanceCharges;  //< BG-20, BG-21
    Totals: TEInvoiceTotals;    //< BG-22
    Taxes: TEInvoiceTaxes;      //< BG-23
    Documents: TEInvoiceDocuments;  //< BG-24
    Lines: TEInvoiceLines;      //< BG-25
    { XML content that has no place in the model (e.g. EXTENDED fields),
      as 'path = value' with local element names }
    Unmapped: TAbStrings;
  end;

  { What became of one rule of the check for an invoice. Applied means: the
    invoice contains what the rule is about and abdecker could decide it
    (rules that cannot be decided reliably stay not applied, see NotChecked). }
  TAbRuleStatus = (arsNotApplied, arsPassed, arsFailed);

  { One rule of the check and what became of it (TAbCheckReport.Rules) }
  TAbRuleResult = record
    ID: string;              //< rule ID, e.g. 'BR-CO-10'
    Status: TAbRuleStatus;   //< not applied, passed or failed
    Origin: TAbOrigin;       //< aboOfficial; aboExtra for own rules and rules applied beyond their rule set
  end;
  { A list of rule results }
  TAbRuleResults = array of TAbRuleResult;

  { What the check found, for the recipient (TAbCheckReport.Summary), by the
    Level of the messages: acsNone no errors or warnings, acsMinor warnings
    only, acsMajor at least one error }
  TAbCheckSummary = (acsNone, acsMinor, acsMajor);

  { The invoice checked as if it were an XRechnung 3.0
    (TAbCheckReport.AsXRechnung): would it pass as one? }
  TAbAsXRechnung = record
    { The check was made: an EN 16931 invoice that is no XRechnung. Not for
      XRechnung itself, EXTENDED, MINIMUM, BASIC WL and ZUGFeRD 1.0 }
    Checked: Boolean;
    { What the rules of XRechnung 3.0 (BR-DE-*, and the PEPPOL-* rules it
      applies) find beyond the report itself: findings already in
      TAbCheckReport.Messages are not repeated. BR-DE-21 (the specification
      identifier must be the one of XRechnung) is left out, it would always
      fail. Relaxed as in the report (TAbCheckReport.ToAuthority) }
    Messages: TAbMessages;
    Errors: Integer;            //< messages with Level abError
    Warnings: Integer;          //< messages with Level abWarning
    { Checked, and no message of at least MinSeverity (by Level): abError =
      would pass as an XRechnung, abWarning = without warnings, too }
    function Passes(MinSeverity: TAbSeverity = abError): Boolean;
  end;

  { Result of the plausibility check }
  TAbCheckReport = record
    Messages: TAbMessages;      //< findings, Code = rule ID (e.g. 'BR-CO-10'), plus load messages
    Errors: Integer;            //< messages with Level abError (relaxed findings one level lower)
    Warnings: Integer;          //< messages with Level abWarning
    RuleSets: TAbStrings;       //< applied rule sets, e.g. 'EN 16931', 'XRechnung 3.0'
    NotChecked: TAbStrings;     //< what this invoice contains but the check does not cover
    NotCheckedDe: TAbStrings;   //< the same in German, same order
    { The invoice evidently goes to a public authority: the buyer reference
      (BT-10) is a Leitweg-ID with valid check digits, or the buyer's
      electronic address (BT-49) has the scheme 0204 (Leitweg-ID). If not,
      findings of the group 'authority' are Relaxed. }
    ToAuthority: Boolean;
    { every rule of the applied rule sets plus rules applied as extra
      checks, ordered by ID (numbers by value: BR-DE-2 before BR-DE-10);
      empty if no rule set was applied }
    Rules: TAbRuleResults;
    { the invoice checked as if it were an XRechnung 3.0 (IJ, 2026-12-23) }
    AsXRechnung: TAbAsXRechnung;
    { True if there is a message of at least MinSeverity, by its Level:
      abError = errors only (the default meaning of "failed"), abWarning =
      errors or warnings, abInfo = any message. NotChecked never counts. }
    function Failed(MinSeverity: TAbSeverity = abError): Boolean;
    { by the Level of the messages (relaxed findings one level lower) }
    function Summary: TAbCheckSummary;
  end;

  { Options for InvoiceFromJson }
  TAbJsonOptions = record
    Today: string;      //< YYYY-MM-DD for {{today}} and the default issue date; '' = system date
    Vars: TAbStrings;   //< placeholder values 'name=value'; they take precedence over the built-ins
    BaseDir: string;    //< folder for attachments given as "file"; '' = not allowed (e.g. server)
  end;

  { Options for Embed }
  TAbEmbedOptions = record
    { Lift a PDF that is not PDF/A to PDF/A-3b in the same update. Lifting
      is not converting: fonts, images and content stay as they are. Added
      are an output intent (sRGB), the PDF/A identification in a new XMP
      packet made from the document information, a document ID; what PDF/A
      does not allow in the dictionaries is put right (annotation flags,
      JavaScript and other actions removed: warning PDFA-ACTIONS, ...). A
      PDF that would need its content, images or fonts changed (e.g. fonts
      not embedded, LZW, CMYK) is refused: errors PDFA-..., and the hint
      PDFA-HOWTO. Not everything PDF/A requires is checked (the font
      programs are not read); veraPDF checks the result in the tests. }
    PdfA: Boolean;
  end;

  { Options for ToHtml }
  TAbHtmlOptions = record
    Lang: string;       //< 'de' or 'en'; '' = 'de'
    Theme: string;      //< 'light' or 'dark'; '' = 'light'
    { '' = attachments (BG-24) in the page as data URIs, to download. Else
      they link to DocumentLink + their index in Inv.Documents (from 0), and
      the page stays small: for a program that shows them itself }
    DocumentLink: string;
  end;

  { The public API of abdecker: read, check, convert and write e-invoices
    (XRechnung, ZUGFeRD, Factur-X; CII and UBL), embed them into PDFs, add and
    remove attachments, show them as HTML.

    All functions are static class functions; there is no instance. No
    exception leaves them: the result (TAbResult) says whether the operation
    worked, the messages (TAbMessages) say what was noticed on the way.

    Input comes as a file name or as bytes (TBytes), as two overloads of the
    same function; the file overload reads the file and calls the other. }
  TAbdecker = class
  public
    { Analyse a PDF or XML file: container, syntax, profile, attachments. }
    class function Info(const FileName: string; out AInfo: TEInvoiceInfo;
      out Msgs: TAbMessages): TAbResult; overload; static;
    { Info for the content of a file. }
    class function Info(const Data: TBytes; out AInfo: TEInvoiceInfo;
      out Msgs: TAbMessages): TAbResult; overload; static;

    { Extract the invoice XML embedded in a ZUGFeRD/Factur-X PDF. The bytes
      are returned unchanged, even if the XML itself is broken. XmlName: the
      name of the embedded file. }
    class function ExtractXML(const FileName: string; out Xml: TBytes;
      out XmlName: string; out Msgs: TAbMessages): TAbResult; overload; static;
    { ExtractXML for the content of a file. }
    class function ExtractXML(const Data: TBytes; out Xml: TBytes;
      out XmlName: string; out Msgs: TAbMessages): TAbResult; overload; static;

    { Read a complete invoice (PDF or XML) into the model. Inv.Info is filled
      as by Info. Malformed numbers are reported, everything else is left to
      the plausibility check. }
    class function Load(const FileName: string; out Inv: TEInvoice;
      out Msgs: TAbMessages): TAbResult; overload; static;
    { Load for the content of a file. }
    class function Load(const Data: TBytes; out Inv: TEInvoice;
      out Msgs: TAbMessages): TAbResult; overload; static;

    { Plausibility check of a loaded invoice: EN 16931 rules, code lists and,
      for XRechnung 3.0, the national rules. The result says whether the
      check could run (abOK, else abInternalError); whether the invoice
      passed is Report.Failed (errors fail, warnings are allowed). Only fully
      implemented rules report; Report.NotChecked lists what could not be
      checked for this invoice. }
    class function Check(const Inv: TEInvoice; out Report: TAbCheckReport): TAbResult; overload; static;
    { Load and check in one go; load messages (e.g. PDF/A) are part of the
      report. The result says whether the invoice could be loaded; check
      errors leave it abOK (see Report.Failed). }
    class function Check(const FileName: string; out Inv: TEInvoice;
      out Report: TAbCheckReport): TAbResult; overload; static;
    { Load and check the content of a file in one go, as with the file name. }
    class function Check(const Data: TBytes; out Inv: TEInvoice;
      out Report: TAbCheckReport): TAbResult; overload; static;

    { Embed a CII invoice into an existing PDF (ZUGFeRD / Factur-X) by an
      incremental update: embedded file, /AF, XMP with the Factur-X schema.
      The XML is embedded unchanged, the original bytes stay untouched. The
      PDF is not converted to PDF/A; if it is not PDF/A already, a warning
      says so, or it is lifted to PDF/A-3b (TAbEmbedOptions.PdfA). UBL is converted to CII first (same content, both are
      bindings of EN 16931; info EMBED-UBL): what lies outside EN 16931 is
      lost (warning EMBED-UBL-LOST), Peppol BIS is embedded as EN 16931
      (info EMBED-PEPPOL). The result is read back and compared before it
      is returned. }
    class function Embed(const PdfFile, XmlFile, OutFile: string;
      out Msgs: TAbMessages): TAbResult; overload; static;
    { Embed with options, e.g. lifting the PDF to PDF/A-3b. }
    class function Embed(const PdfFile, XmlFile, OutFile: string; const Options: TAbEmbedOptions;
      out Msgs: TAbMessages): TAbResult; overload; static;
    { Embed for the content of the files; OutPdf: the new PDF. }
    class function Embed(const Pdf, Xml: TBytes; out OutPdf: TBytes;
      out Msgs: TAbMessages): TAbResult; overload; static;
    { Embed for the content of the files, with options. }
    class function Embed(const Pdf, Xml: TBytes; const Options: TAbEmbedOptions; out OutPdf: TBytes;
      out Msgs: TAbMessages): TAbResult; overload; static;

    { Remove the invoice XML from a ZUGFeRD/Factur-X PDF, the counterpart of
      Embed: an incremental update takes the file out of the embedded files
      and /AF, and the ZUGFeRD/Factur-X properties out of the XMP metadata.
      Other attachments stay. The data of the XML is then overwritten in place
      (it is no longer referenced; same length, so the file structure stays
      valid). Exceptions, each with an info message: signed PDFs (the
      signature covers those bytes) and PDFs in which other parts still refer
      to the file; there the XML stays in the earlier revision of the file.
      XmlName: the name of the removed file. }
    class function Strip(const PdfFile, OutFile: string; out XmlName: string;
      out Msgs: TAbMessages): TAbResult; overload; static;
    { Strip for the content of a file; OutPdf: the new PDF. }
    class function Strip(const Pdf: TBytes; out OutPdf: TBytes; out XmlName: string;
      out Msgs: TAbMessages): TAbResult; overload; static;

    { Add files to an invoice XML (CII or UBL) as supporting documents
      (BG-24, embedded base64), from their file names. ID is the file name,
      MimeType the type derived from the file extension. Allowed types
      (EN 16931): PDF, PNG, JPEG, CSV, XLSX, ODS. Not for the CII profiles
      MINIMUM, BASIC WL and BASIC, which have no attachments. The XML is not
      rebuilt: the documents are inserted as text, everything else stays
      byte for byte.

      A ZUGFeRD/Factur-X PDF works as well (XmlFile and OutFile are then
      PDFs): the documents go into its invoice XML, never into the PDF
      itself; an incremental update puts the changed XML in place of the old
      one (same name, relationship and XMP), the old data is overwritten as
      with Strip. }
    class function Attach(const XmlFile: string; const Files: array of string;
      const OutFile: string; out Msgs: TAbMessages): TAbResult; overload; static;
    { Attach for the content of an invoice XML or PDF (Xml, OutXml), with the
      documents given in full. Per document Content and FileName are needed
      (a path in FileName is dropped); ID defaults to the file name, MimeType
      to the type derived from the file extension. }
    class function Attach(const Xml: TBytes; const Docs: TEInvoiceDocuments;
      out OutXml: TBytes; out Msgs: TAbMessages): TAbResult; overload; static;

    { Remove one of the files that come with an invoice, the counterpart of
      Attach. Index: its position in the list of Attachments (from 0).

      A supporting document (BG-24) of an invoice XML (CII or UBL): its
      element is cut out of the XML, everything else stays byte for byte.

      A file embedded in a PDF: an incremental update takes it out of the
      embedded files and /AF; its data is then overwritten as with Strip
      (not in signed PDFs, not if other parts still refer to it).

      A BG-24 document of the invoice inside a PDF: cut out of the XML as
      above; an incremental update puts the changed XML in place of the old
      one (same name, relationship and XMP), the old data is then
      overwritten as above.

      Not: the invoice XML of a PDF (that is Strip). Name: the name of the
      removed file (its ID if it has none). The result is read back and
      compared before it is returned. }
    class function Detach(const InFile: string; Index: Integer; const OutFile: string;
      out Name: string; out Msgs: TAbMessages): TAbResult; overload; static;
    { Detach for the content of a file; OutData: the new file. }
    class function Detach(const Data: TBytes; Index: Integer; out OutData: TBytes;
      out Name: string; out Msgs: TAbMessages): TAbResult; overload; static;

    { All files that come with an invoice, with content: for a PDF its
      embedded files (the invoice XML marked IsInvoice) and the supporting
      documents (BG-24) of the invoice; for an XML its BG-24 documents.
      A PDF without invoice is fine (abOK, its embedded files). }
    class function Attachments(const FileName: string; out Files: TEInvoiceFiles;
      out Msgs: TAbMessages): TAbResult; overload; static;
    { Attachments for the content of a file. }
    class function Attachments(const Data: TBytes; out Files: TEInvoiceFiles;
      out Msgs: TAbMessages): TAbResult; overload; static;

    { The invoice model as CII (UN/CEFACT D16B, as used by ZUGFeRD 2,
      Factur-X and XRechnung). The writer puts out every filled field of the
      model as it is: no calculation, no defaults, no decisions (the profile
      comes from Inv.Specification). The result is read back and must give
      the same model, else nothing is returned (abInternalError). Then it is
      checked: Report holds the findings, the XML is returned anyway (abOK);
      whether check errors stop is up to the caller (Report.Failed). }
    class function WriteCII(const Inv: TEInvoice; out Xml: TBytes;
      out Report: TAbCheckReport): TAbResult; static;

    { An invoice in the own JSON format (see templates/) as model, ready for
      WriteCII: placeholders (today, own variables) replaced, defaults and
      calculated values filled in (line numbers, line amounts, VAT
      breakdown, totals, rounding). Errors of the format (JSON syntax,
      unknown or duplicate fields, wrong types, unknown placeholders, given
      totals that differ ...) give abInvalidData, each message with line and
      column, its path (TAbMessage.Paths) and the business terms of the
      field. Whether the invoice is complete is up to the check (WriteCII): a
      missing field is no format error (a line without quantity: BR-22), only
      what the format cannot do without. A value that is no number or no date
      is an error in Msgs (JSON-VALUE) that does not stop reading: abOK and
      the invoice without the value, so that the check (WriteCII) can report
      what else is wrong, all at once. Such an invoice must not be issued:
      with abOK, too, an error in Msgs means no output (as abdecker create). }
    class function InvoiceFromJson(const Json: TBytes; const Options: TAbJsonOptions;
      out Inv: TEInvoice; out Msgs: TAbMessages): TAbResult; static;
    { For an invoice from InvoiceFromJson: the fields of the format that the
      findings are about (TAbMessage.Paths, from Fields and Line through
      data/fields.txt), e.g. 'lines[2].vat' for BT-152 in line 2. A message
      that has paths keeps them; terms without a field of their own (BT-131,
      calculated by abdecker) give none. }
    class procedure AddJsonPaths(var Msgs: TAbMessages); static;
    { Placeholder values from a JSON object ('name=value' for TAbJsonOptions.Vars):
      only the strings and numbers at the top level, everything else is
      ignored. abInvalidData if the JSON is broken or not an object. }
    class function VarsFromJson(const Json: TBytes; out Vars: TAbStrings;
      out Msgs: TAbMessages): TAbResult; static;

    { The invoice as a standalone HTML page (CSS inside, no JavaScript),
      light or dark, in German or English (Options).

      The page is made of blocks: Blocks names them, separated by commas, in
      the order wanted; left out, all of them in the default order
      (AbHtmlBlocks). 'check' runs the plausibility check and shows its
      result. 'payment' is what is to be paid, for a credit transfer like a
      transfer form with GiroCode; 'header,check,payment,footer' makes a page
      to print or pay. Blocks = '' gives the empty page, a template for own
      content.

      The blocks stand between the comments <!-- abdecker:content --> and
      <!-- /abdecker:content -->; <!-- abdecker:head --> marks the end of the
      head, where own styles can go.

      abUnsupported, and Html = '', for an unknown language, theme or block. }
    class function ToHtml(const Inv: TEInvoice; const Options: TAbHtmlOptions; out Html: string;
      const Blocks: string = AbHtmlBlocks): TAbResult; overload; static;
    { ToHtml with a check result of the caller for the block 'check' instead
      of Check(Inv): a report of Check(Data, ...) or Check(FileName, ...)
      shows the load messages (PDF/A, profile, broken numbers) as well. }
    class function ToHtml(const Inv: TEInvoice; const Report: TAbCheckReport; const Options: TAbHtmlOptions;
      out Html: string; const Blocks: string = AbHtmlBlocks): TAbResult; overload; static;
    { The text of the GiroCode (EPC QR code, version 002, UTF-8) to pay the
      invoice by SEPA credit transfer; '' if there is none: not a credit
      transfer, not EUR, no valid IBAN, nothing due, credit note. Draw it with
      QrCodeSvg. }
    class function GiroCode(const Inv: TEInvoice): string; static;
    { A QR code as SVG: the text as UTF-8 in byte mode, error correction
      level M (as the GiroCode demands), quiet zone of four modules. '' if the
      text is too long (more than 2331 bytes). }
    class function QrCodeSvg(const Text: string): string; static;

    { The result of Info as JSON. The JSON functions give the common format
      of the command line (--json) and the server. Fields are only ever
      added, never renamed. FileName goes into the field "file" (may be
      empty). Lang 'de' or 'en' (all the JSON functions): every message also
      gets "localText", its text for a reader in that language (MessageText
      with MessageDetail); '' = none. }
    class function InfoToJson(const FileName: string; r: TAbResult; const AInfo: TEInvoiceInfo;
      const Msgs: TAbMessages; const Lang: string = ''): string; static;
    { The result of Check as JSON. WithRules: also the field "rules", the
      status of every rule (Report.Rules). }
    class function CheckToJson(const FileName: string; r: TAbResult; const Inv: TEInvoice;
      const Report: TAbCheckReport; WithRules: Boolean = false; const Lang: string = ''): string; static;
    { The result of Attachments as JSON. WithContent: the content
      base64-encoded in "content". }
    class function AttachmentsToJson(const FileName: string; r: TAbResult; const Files: TEInvoiceFiles;
      const Msgs: TAbMessages; WithContent: Boolean = false; const Lang: string = ''): string; static;
    { The invoice for further processing (accounting import, scripts): a
      reduced, flat view, not the whole model. Field names as in the own
      format (InvoiceFromJson) where the meaning is the same, plus line
      amounts, VAT breakdown, document level allowances and charges, payment
      means, prepaid amount, attachments as metadata. Empty fields are left
      out, amounts are JSON numbers exactly as in the invoice. Not meant as
      input for InvoiceFromJson. Msgs: those of loading. }
    class function InvoiceToJson(const FileName: string; r: TAbResult; const Inv: TEInvoice;
      const Msgs: TAbMessages; const Lang: string = ''): string; static;
    { Result code and messages only as JSON, e.g. for errors or binary
      results. }
    class function MessagesToJson(r: TAbResult; const Msgs: TAbMessages; const Lang: string = ''): string;
      overload; static;
    { The same with a result word of the caller, e.g. 'not-found' (serve). }
    class function MessagesToJson(const AResult: string; const Msgs: TAbMessages;
      const Lang: string = ''): string; overload; static;

    { The stable code word of a result as in the JSON output, e.g. 'ok',
      'no-invoice'. The ...Code functions give the code words of the JSON
      output; they do not change between versions. }
    class function ResultCode(r: TAbResult): string; static;
    { The code word of a syntax, e.g. 'cii', 'ubl-invoice'; '' = unknown. }
    class function SyntaxCode(s: TEInvoiceSyntax): string; static;
    { The code word of a profile, e.g. 'en16931', 'xrechnung'; '' = unknown. }
    class function ProfileCode(p: TEInvoiceProfile): string; static;
    { The code word of a container: 'xml', 'pdf'; '' = unknown. }
    class function ContainerCode(c: TEInvoiceContainer): string; static;
    { The code word of a severity: 'info', 'warning', 'error'. }
    class function SeverityCode(s: TAbSeverity): string; static;
    { The code word of an origin: 'file', 'official', 'extra'. }
    class function OriginCode(o: TAbOrigin): string; static;
    { The code word of a rule status: 'not-applied', 'passed', 'failed'. }
    class function RuleStatusCode(s: TAbRuleStatus): string; static;
    { The code word of a summary: 'none', 'minor', 'major'. }
    class function SummaryCode(s: TAbCheckSummary): string; static;

    { The text of a message for a reader of the invoice (its recipient): what
      is, in one sentence, without field numbers and without the Detail.
      Codes without a text of their own, and messages whose values do not
      fit the text: TAbMessage.Text (technical, English).

      The texts of the check report (MessageText, MessageHint, Phrase) come
      in German or English: Lang 'de' or 'en', '' = 'de'. They are taken
      from data/rules.txt, data/messages.txt, data/texts-de.txt and
      data/texts-en.txt. }
    class function MessageText(const m: TAbMessage; const Lang: string = ''): string; static;
    { Why a message matters, as a fact, in German or English (see
      MessageText); '' = none. }
    class function MessageHint(const m: TAbMessage; const Lang: string = ''): string; static;
    { What a message is about: one of AbGroups. Codes without a text of their
      own: 'file' for messages of reading the file, else 'form'. }
    class function MessageGroup(const m: TAbMessage): string; static;
    { The business terms of a message (TAbMessage.Fields; if empty, those
      of its rule), e.g. 'BT-40, BT-55'; '' = none. }
    class function MessageFields(const m: TAbMessage): string; static;
    { Where in the invoice, from TAbMessage.Detail; in German with German
      words and decimal commas, e.g. 'Position 2: 99,50; erwartet 100,00'. }
    class function MessageDetail(const m: TAbMessage; const Lang: string = ''): string; static;
    { A sentence of the check report, in German or English (see MessageText):
      'group.<group>' (names of the groups), 'note.tax' (one sentence for the
      group tax), 'relaxed' (for a Relaxed finding), 'summary.none',
      'summary.minor', 'summary.major' (the sentence on top, by
      TAbCheckReport.Summary); '' for an unknown key. }
    class function Phrase(const Key: string; const Lang: string = ''): string; static;

    { A result in a few English words, e.g. 'Broken PDF'. }
    class function ResultText(r: TAbResult): string; static;
    { The name of a syntax, e.g. 'UN/CEFACT CII', 'UBL Invoice'. }
    class function SyntaxName(s: TEInvoiceSyntax): string; static;
    { The name of a profile, e.g. 'EN 16931', 'XRECHNUNG', 'BASIC WL'. }
    class function ProfileName(p: TEInvoiceProfile): string; static;
    { The English name of an invoice type code (BT-3), e.g. 'Credit note'
      for '381'; '' for a code without a name. }
    class function TypeCodeName(const Code: string): string; static;
  end;


implementation

uses
{$IF DEFINED(FPC) and DEFINED(UNIX)}
  cwstring,  // UTF-8 <-> UnicodeString (literals with umlauts are UnicodeString)
{$IFEND}
  abdecker.util, abdecker.xml, abdecker.read, abdecker.cii, abdecker.check, abdecker.embed, abdecker.html,
  abdecker.attach, abdecker.json, abdecker.format, abdecker.payment, abdecker.qr, abdecker.texts;

{ ===========================================================================
  Decimal numbers
  =========================================================================== }

const
  MaxScale = 18;
  Pow10: array[0..MaxScale] of Int64 = (1, 10, 100, 1000, 10000, 100000,
    1000000, 10000000, 100000000, 1000000000, 10000000000, 100000000000,
    1000000000000, 10000000000000, 100000000000000, 1000000000000000,
    10000000000000000, 100000000000000000, 1000000000000000000);

function MulChk(a, b: Int64; out r: Int64): Boolean;
begin
  r := 0;
  if (a = 0) or (b = 0) then exit(true);
  if (a = Low(Int64)) or (b = Low(Int64)) or (Abs(a) > High(Int64) div Abs(b)) then exit(false);
  r := a * b;
  result := true;
end;

function AddChk(a, b: Int64; out r: Int64): Boolean;
begin
  r := 0;
  if ((b > 0) and (a > High(Int64) - b)) or ((b < 0) and (a < Low(Int64) - b)) then exit(false);
  r := a + b;
  result := true;
end;

function DecInvalid: TAbDecimal;
begin
  result := Default(TAbDecimal);
  result.Present := true;
  result.Text := '?';
end;

{ Brings A and B to the larger of both scales. }
function AlignScale(var a, b: TAbDecimal): Boolean;
var
  v: Int64;
begin
  result := true;

  if a.Scale < b.Scale then begin
    result := (b.Scale - a.Scale <= MaxScale) and MulChk(a.Value, Pow10[b.Scale - a.Scale], v);
    a.Value := v;
    a.Scale := b.Scale;
  end else if b.Scale < a.Scale then begin
    result := (a.Scale - b.Scale <= MaxScale) and MulChk(b.Value, Pow10[a.Scale - b.Scale], v);
    b.Value := v;
    b.Scale := a.Scale;
  end;
end;

{ Q := N / D rounded half away from zero }
function DivRound(n, d: Int64): Int64;
var
  r: Int64;
begin
  result := n div d;
  r := Abs(n mod d);
  if r >= Abs(d) - r then begin
    if (n < 0) <> (d < 0) then begin
      Dec(result);
    end else begin
      Inc(result);
    end;
  end;
end;

class function TAbDecimal.Parse(const s: string): TAbDecimal;
var
  i, n, sig: Integer;
  neg, dot: Boolean;
  intPart, frac, digits: string;
  v: Int64;
  c: Char;
begin
  result := Default(TAbDecimal);
  result.Text := Trim(s);
  result.Valid := true;
  n := Length(result.Text);
  if n = 0 then exit;
  result.Present := true;
  result.Valid := false;
  i := 1;
  neg := false;
  c := result.Text[1];
  if (c = '+') or (c = '-') then begin
    neg := c = '-';
    Inc(i);
  end;

  intPart := '';
  frac := '';
  dot := false;

  while i <= n do begin
    c := result.Text[i];
    if (c >= '0') and (c <= '9') then begin
      if dot then begin
        frac := frac + c;
      end else begin
        intPart := intPart + c;
      end;
    end else if (c = '.') and not dot then begin
      dot := true;
    end else begin
      exit;
    end;

    Inc(i);
  end;

  if intPart + frac = '' then exit;
  // trailing zeros of the fraction carry no value: drop them if they don't fit
  digits := intPart + frac;
  sig := Length(digits);
  i := 1;
  while (i < sig) and (digits[i] = '0') do begin
    Inc(i);
  end;

  sig := sig - i + 1;
  while ((sig > 18) or (Length(frac) > MaxScale)) and (frac <> '') and (frac[Length(frac)] = '0') do begin
    SetLength(frac, Length(frac) - 1);
    Dec(sig);
  end;

  if (sig > 18) or (Length(frac) > MaxScale) then exit;
  v := 0;
  digits := intPart + frac;

  for i := 1 to Length(digits) do begin
    v := v * 10 + (Ord(digits[i]) - Ord('0'));
  end;

  if neg then v := -v;
  result.Value := v;
  result.Scale := Length(frac);
  result.Valid := true;
end;

class function TAbDecimal.FromInt(v: Int64; AScale: Integer): TAbDecimal;
begin
  result := Default(TAbDecimal);
  result.Value := v;
  result.Scale := AScale;
  result.Present := true;
  result.Valid := true;
end;

function TAbDecimal.ToString: string;
var
  s: string;
begin
  if not Present then exit('');
  if not Valid or (Value = Low(Int64)) then exit(Text);
  s := IntToStr(Abs(Value));

  if Scale > 0 then begin
    while Length(s) <= Scale do begin
      s := '0' + s;
    end;

    s := Copy(s, 1, Length(s) - Scale) + '.' + Copy(s, Length(s) - Scale + 1, Scale);
  end;

  if Value < 0 then s := '-' + s;
  result := s;
end;

function TAbDecimal.IsUsable: Boolean;
begin
  result := Valid or not Present;
end;

function TAbDecimal.IsZero: Boolean;
begin
  result := Value = 0;
end;

function TAbDecimal.Sign: Integer;
begin
  if Value < 0 then result := -1
  else if Value > 0 then result := 1
  else result := 0;
end;

function TAbDecimal.Add(const b: TAbDecimal): TAbDecimal;
var
  x, y: TAbDecimal;
  v: Int64;
begin
  if not (IsUsable and b.IsUsable) then exit(DecInvalid);
  x := Self;
  y := b;
  if not AlignScale(x, y) or not AddChk(x.Value, y.Value, v) then exit(DecInvalid);
  result := FromInt(v, x.Scale);
end;

function TAbDecimal.Sub(const b: TAbDecimal): TAbDecimal;
var
  y: TAbDecimal;
begin
  y := b;
  y.Value := -y.Value;
  result := Add(y);
end;

function TAbDecimal.Mul(const b: TAbDecimal): TAbDecimal;
var
  v: Int64;
begin
  if not (IsUsable and b.IsUsable) or not MulChk(Value, b.Value, v) then exit(DecInvalid);
  result := FromInt(v, Scale + b.Scale);
  if result.Scale > MaxScale then result := result.Rounded(MaxScale);
end;

function TAbDecimal.Divide(const b: TAbDecimal; Digits: Integer): TAbDecimal;
var
  e: Integer;
  n, d: Int64;
begin
  if not (IsUsable and b.IsUsable) or (b.Value = 0) or (Digits < 0) or (Digits > MaxScale) then begin
    exit(DecInvalid);
  end;
  // (Value / 10^Scale) / (B.Value / 10^B.Scale), result scaled by 10^Digits
  e := b.Scale - Scale + Digits;
  n := Value;
  d := b.Value;

  if e >= 0 then begin
    if (e > MaxScale) or not MulChk(n, Pow10[e], n) then exit(DecInvalid);
  end else if (-e > MaxScale) or not MulChk(d, Pow10[-e], d) then exit(DecInvalid);

  result := FromInt(DivRound(n, d), Digits);
end;

function TAbDecimal.Rounded(Digits: Integer): TAbDecimal;
begin
  result := Self;
  result.Text := '';
  if not Valid then exit(Self);
  if Digits < 0 then Digits := 0;

  while result.Scale - Digits > MaxScale do begin
    result.Value := result.Value div 10;
    Dec(result.Scale);
  end;

  if result.Scale <= Digits then exit;
  result.Value := DivRound(result.Value, Pow10[result.Scale - Digits]);
  result.Scale := Digits;
end;

function TAbDecimal.Normalized: TAbDecimal;
begin
  result := Self;
  if not Valid then exit;
  result.Text := '';

  while (result.Scale > 0) and (result.Value mod 10 = 0) do begin
    result.Value := result.Value div 10;
    Dec(result.Scale);
  end;
end;

function TAbDecimal.Compare(const b: TAbDecimal): Integer;
var
  x, y: TAbDecimal;
begin
  x := Self;
  y := b;
  if not AlignScale(x, y) then begin
    // very different magnitudes: integer parts decide
    x.Value := Value div Pow10[Scale];
    y.Value := b.Value div Pow10[b.Scale];
  end;

  if x.Value < y.Value then result := -1
  else if x.Value > y.Value then result := 1
  else result := 0;
end;

function TAbDecimal.Equals(const b: TAbDecimal): Boolean;
begin
  result := Compare(b) = 0;
end;

{ ===========================================================================
  Public API
  =========================================================================== }

class function TAbdecker.Info(const FileName: string; out AInfo: TEInvoiceInfo; out Msgs: TAbMessages): TAbResult;
var
  data, xml: TBytes;
  doc: TXDoc;
begin
  AInfo := Default(TEInvoiceInfo);
  Msgs := nil;
  if not ReadAllBytes(FileName, data, Msgs) then exit(abFileError);
  result := SafeAnalyze(data, AInfo, xml, doc, Msgs);
end;

class function TAbdecker.Info(const Data: TBytes; out AInfo: TEInvoiceInfo; out Msgs: TAbMessages): TAbResult;
var
  xml: TBytes;
  doc: TXDoc;
begin
  AInfo := Default(TEInvoiceInfo);
  Msgs := nil;
  result := SafeAnalyze(Data, AInfo, xml, doc, Msgs);
end;

class function TAbdecker.ExtractXML(const Data: TBytes; out Xml: TBytes; out XmlName: string;
  out Msgs: TAbMessages): TAbResult;
var
  info: TEInvoiceInfo;
  doc: TXDoc;
begin
  Msgs := nil;
  XmlName := '';
  info := Default(TEInvoiceInfo);
  result := SafeAnalyze(Data, info, Xml, doc, Msgs);

  if info.Container = eicontXML then begin
    Xml := nil;
    AddMsg(Msgs, abError, 'EXTRACT-XML', 'The input is already XML, there is nothing to extract');
    exit(abUnsupported);
  end;

  if (info.Container = eicontPDF) and (Length(Xml) > 0) then begin
    // the embedded XML is returned even if it is broken or of unknown type
    XmlName := info.InvoiceFileName;
    result := abOK;
  end else begin
    Xml := nil;
  end;
end;

class function TAbdecker.ExtractXML(const FileName: string; out Xml: TBytes; out XmlName: string;
  out Msgs: TAbMessages): TAbResult;
var
  data: TBytes;
  m: TAbMessages;
begin
  Xml := nil;
  XmlName := '';
  m := nil;
  if not ReadAllBytes(FileName, data, m) then begin
    Msgs := m;
    exit(abFileError);
  end;

  result := ExtractXML(data, Xml, XmlName, Msgs);
end;

class function TAbdecker.Load(const Data: TBytes; out Inv: TEInvoice;
  out Msgs: TAbMessages): TAbResult;
var
  xml: TBytes;
  doc: TXDoc;
begin
  Inv := Default(TEInvoice);
  Msgs := nil;
  result := SafeAnalyze(Data, Inv.Info, xml, doc, Msgs);
  if result <> abOK then exit;

  try
    ReadModel(doc, Inv, Msgs);
  except
    on e: Exception do begin
      AddMsg(Msgs, abError, 'INTERNAL', 'Internal error: %s', [e.Message]);
      result := abInternalError;
    end;
  end;
end;

class function TAbdecker.Load(const FileName: string; out Inv: TEInvoice;
  out Msgs: TAbMessages): TAbResult;
var
  data: TBytes;
  m: TAbMessages;
begin
  m := nil;
  if not ReadAllBytes(FileName, data, m) then begin
    Inv := Default(TEInvoice);
    Msgs := m;
    exit(abFileError);
  end;

  result := Load(data, Inv, Msgs);
end;

procedure CountMessages(var Report: TAbCheckReport);
var
  i: Integer;
begin
  Report.Errors := 0;
  Report.Warnings := 0;

  // by the Level: a relaxed error counts as a warning (as in Summary)
  for i := 0 to High(Report.Messages) do begin
    case Report.Messages[i].Level of
      abError: Inc(Report.Errors);
      abWarning: Inc(Report.Warnings);
    end;
  end;
end;

class function TAbdecker.Check(const Inv: TEInvoice; out Report: TAbCheckReport): TAbResult;
begin
  Report := Default(TAbCheckReport);
  result := abOK;

  try
    CheckInvoice(Inv, Report);
  except
    on e: Exception do begin
      AddMsg(Report.Messages, abError, 'INTERNAL', 'Internal error: %s', [e.Message]);
      result := abInternalError;
    end;
  end;

  CountMessages(Report);
end;

class function TAbdecker.Check(const Data: TBytes; out Inv: TEInvoice;
  out Report: TAbCheckReport): TAbResult;
var
  msgs: TAbMessages;
begin
  Report := Default(TAbCheckReport);
  result := Load(Data, Inv, msgs);
  if result = abOK then begin
    result := Check(Inv, Report);
  end;
  // load messages first, then the findings
  Report.Messages := Concat(msgs, Report.Messages);
  CountMessages(Report);
end;

class function TAbdecker.Check(const FileName: string; out Inv: TEInvoice;
  out Report: TAbCheckReport): TAbResult;
var
  data: TBytes;
begin
  Report := Default(TAbCheckReport);
  if not ReadAllBytes(FileName, data, Report.Messages) then begin
    Inv := Default(TEInvoice);
    CountMessages(Report);
    exit(abFileError);
  end;

  result := Check(data, Inv, Report);
end;

function SameBytes(const a, b: TBytes): Boolean;
begin
  result := (Length(a) = Length(b)) and ((Length(a) = 0) or CompareMem(@a[0], @b[0], Length(a)));
end;

{ UBL -> model -> CII for embedding: both are bindings of EN 16931, so the
  content stays the same (WriteCII checks that). Lost: what lies outside
  EN 16931 (not mapped by the reader), with a warning. Peppol BIS is no
  ZUGFeRD/Factur-X profile: such an invoice also meets EN 16931 (Peppol is
  a CIUS of it), so it is embedded as EN 16931, with a note. }
function UblToCii(const Ubl: TBytes; out Cii: TBytes; var Msgs: TAbMessages): TAbResult;
const
  SpecEN16931 = 'urn:cen.eu:en16931:2017';
var
  inv: TEInvoice;
  rep: TAbCheckReport;
  m: TAbMessages;
  lost: TStringList;
  i, p: Integer;
  s: string;
begin
  Cii := nil;
  result := TAbdecker.Load(Ubl, inv, m);

  if result <> abOK then begin
    Msgs := Concat(Msgs, m);
    exit;
  end;

  if inv.Info.Profile = eiprofPeppol then begin
    AddMsg(Msgs, abInfo, 'EMBED-PEPPOL', Format('Peppol BIS is no ZUGFeRD/Factur-X profile; embedded as ' +
      'EN 16931 (specification identifier BT-24 "%s" instead of "%s"), which every Peppol BIS invoice ' +
      'also meets', [SpecEN16931, inv.Specification]));
    inv.Specification := SpecEN16931;
  end;

  if Length(inv.Unmapped) > 0 then begin
    lost := TStringList.Create;

    try
      lost.UseLocale := false;   // the same order everywhere
      lost.Sorted := true;
      lost.Duplicates := dupIgnore;

      for i := 0 to High(inv.Unmapped) do begin
        s := inv.Unmapped[i];
        p := Pos(' = ', s);
        if p > 0 then s := Copy(s, 1, p - 1);
        lost.Add(s);
      end;

      s := '';

      for i := 0 to lost.Count - 1 do begin
        if s <> '' then s := s + ', ';
        s := s + lost[i];
      end;
    finally
      lost.Free;
    end;

    AddMsg(Msgs, abWarning, 'EMBED-UBL-LOST',
      'Content of the UBL outside EN 16931 has no place in CII and is left out: ' + s);
  end;

  result := TAbdecker.WriteCII(inv, Cii, rep);

  if result <> abOK then begin
    for i := 0 to High(rep.Messages) do begin
      if rep.Messages[i].Origin = aboFile then AddMsg(Msgs, rep.Messages[i].Severity, rep.Messages[i].Code,
        rep.Messages[i].Text);
    end;

    Cii := nil;
    exit;
  end;

  AddMsg(Msgs, abInfo, 'EMBED-UBL', 'UBL converted to CII (the same content according to EN 16931); ' +
    'the PDF contains the CII');
end;

class function TAbdecker.Embed(const Pdf, Xml: TBytes; out OutPdf: TBytes;
  out Msgs: TAbMessages): TAbResult;
var
  o: TAbEmbedOptions;
begin
  o := Default(TAbEmbedOptions);
  result := Embed(Pdf, Xml, o, OutPdf, Msgs);
end;

class function TAbdecker.Embed(const Pdf, Xml: TBytes; const Options: TAbEmbedOptions; out OutPdf: TBytes;
  out Msgs: TAbMessages): TAbResult;
var
  xmpMsg, lift: Boolean;
  xi, pi, vi: TEInvoiceInfo;
  m: TAbMessages;
  r: TAbResult;
  name, level, rel, vName: string;
  inv: TEInvoice;
  rep: TAbCheckReport;
  back, x: TBytes;
  i: Integer;
begin
  OutPdf := nil;
  Msgs := nil;
  x := Xml;

  try
    // the invoice: CII with a known profile (UBL is converted)
    r := Info(x, xi, m);
    if (r <> abOK) and (xi.Container <> eicontPDF) then begin
      Msgs := m;
      exit(r);
    end;

    if xi.Container <> eicontXML then begin
      AddMsg(Msgs, abError, 'EMBED-NOT-XML', 'The invoice must be an XML file');
      exit(abUnsupported);
    end;

    if xi.Syntax in [eisynUBLInvoice, eisynUBLCreditNote] then begin
      r := UblToCii(Xml, x, Msgs);
      if r <> abOK then exit(r);
      Info(x, xi, m);
    end;

    if xi.Syntax <> eisynCII then begin
      AddMsg(Msgs, abError, 'EMBED-SYNTAX', 'Only CII according to ZUGFeRD 2 / Factur-X can be embedded');
      exit(abUnsupported);
    end;

    rel := 'Alternative';

    case xi.Profile of
      eiprofMinimum: begin level := 'MINIMUM'; rel := 'Data'; end;
      eiprofBasicWL: begin level := 'BASIC WL'; rel := 'Data'; end;
      eiprofBasic: level := 'BASIC';
      eiprofComfort, eiprofEN16931: level := 'EN 16931';
      eiprofExtended: level := 'EXTENDED';
      eiprofXRechnung: level := 'XRECHNUNG';
    else
      AddMsg(Msgs, abError, 'EMBED-PROFILE',
        Format('The invoice profile is unknown (identifier "%s")', [xi.GuidelineID]));
      exit(abUnsupported);
    end;

    if xi.Profile = eiprofXRechnung then begin
      name := 'xrechnung.xml';
    end else begin
      name := 'factur-x.xml';
    end;

    // the PDF: readable, no invoice inside yet
    r := Info(Pdf, pi, m);

    if pi.Container <> eicontPDF then begin
      AddMsg(Msgs, abError, 'EMBED-NOT-PDF', 'The first file is not a PDF');
      exit(abUnsupported);
    end;

    for i := 0 to High(m) do begin
      if m[i].Code = 'PDF-XREF' then begin
        AddMsg(Msgs, abError, 'EMBED-BROKEN',
          'The PDF structure is broken, an update cannot be appended safely');
        exit(abBrokenPDF);
      end;
    end;

    if r = abOK then begin
      AddMsg(Msgs, abError, 'EMBED-EXISTS',
        Format('The PDF already contains an e-invoice (%s)', [pi.InvoiceFileName]));
      exit(abUnsupported);
    end;

    if r <> abNoInvoice then begin
      Msgs := Concat(Msgs, m);
      exit(r);
    end;

    // hints that do not stop us
    lift := Options.PdfA and (pi.PDFAPart = '');

    if (pi.PDFAPart = '') and not lift then begin
      AddMsg(Msgs, abWarning, 'EMBED-NO-PDFA',
        'The PDF is not PDF/A. ZUGFeRD/Factur-X require PDF/A-3; the result contains ' +
        'the invoice and its metadata but is formally not a valid ZUGFeRD PDF. Lifting ' +
        'it to PDF/A-3b on the way can be asked for (option PdfA; CLI: embed --pdfa; ' +
        'serve: /embed?pdfa=1).');
    end;

    if Load(x, inv, m) = abOK then begin
      Check(inv, rep);

      if rep.Errors > 0 then begin
        AddMsg(Msgs, abWarning, 'EMBED-CHECK',
          Format('The invoice has %d check error(s) (details: abdecker check)', [rep.Errors]));
      end;
    end;

    r := EmbedInvoice(Pdf, x, name, level, rel, pi.PDFAPart, pi.PDFAConformance, lift, OutPdf, Msgs);
    if r <> abOK then begin
      OutPdf := nil;
      exit(r);
    end;

    // read the result back: it must contain exactly this invoice
    r := ExtractXML(OutPdf, back, vName, m);
    Info(OutPdf, vi, m);

    if lift and ((vi.PDFAPart <> '3') or (vi.PDFAConformance <> 'B')) then r := abInternalError;

    if (r <> abOK) or not SameBytes(back, x) or (vName <> name) or (vi.Profile <> xi.Profile) then begin
      OutPdf := nil;
      AddMsg(Msgs, abError, 'EMBED-VERIFY', 'The generated PDF fails the self-check (please report)');
      exit(abInternalError);
    end;

    for i := 0 to High(m) do begin
      xmpMsg := (m[i].Code = 'ZF-XMP') or (m[i].Code = 'ZF-XMP-PROFILE') or (m[i].Code = 'ZF-XMP-FILENAME') or
        (m[i].Code = 'ZF-AF');

      if xmpMsg then begin
        OutPdf := nil;
        AddMsg(Msgs, abError, 'EMBED-VERIFY', 'Self-check: ' + m[i].Text + ' (please report)');
        exit(abInternalError);
      end;
    end;

    if lift then AddMsg(Msgs, abInfo, 'PDFA-LIFTED', 'The PDF was lifted to PDF/A-3b');
    result := abOK;
  except
    on e: Exception do begin
      OutPdf := nil;
      AddMsg(Msgs, abError, 'INTERNAL', 'Internal error: %s', [e.Message]);
      result := abInternalError;
    end;
  end;
end;

function WriteAllBytes(const FileName: string; const Data: TBytes; var Msgs: TAbMessages): Boolean;
var
  fs: TFileStream;
begin
  result := false;

  try
    fs := TFileStream.Create(FileName, fmCreate);

    try
      if Length(Data) > 0 then begin
        fs.WriteBuffer(Data[0], Length(Data));
      end;
    finally
      fs.Free;
    end;

    result := true;
  except
    on e: Exception do
      AddMsg(Msgs, abError, 'FILE', Format('The file "%s" cannot be written: %s', [FileName, e.Message]));
  end;
end;

class function TAbdecker.Embed(const PdfFile, XmlFile, OutFile: string;
  out Msgs: TAbMessages): TAbResult;
var
  o: TAbEmbedOptions;
begin
  o := Default(TAbEmbedOptions);
  result := Embed(PdfFile, XmlFile, OutFile, o, Msgs);
end;

class function TAbdecker.Embed(const PdfFile, XmlFile, OutFile: string; const Options: TAbEmbedOptions;
  out Msgs: TAbMessages): TAbResult;
var
  pdf, xml, res: TBytes;
begin
  Msgs := nil;
  if not ReadAllBytes(PdfFile, pdf, Msgs) or not ReadAllBytes(XmlFile, xml, Msgs) then begin
    exit(abFileError);
  end;

  result := Embed(pdf, xml, Options, res, Msgs);
  if (result = abOK) and not WriteAllBytes(OutFile, res, Msgs) then result := abFileError;
end;

class function TAbdecker.Strip(const Pdf: TBytes; out OutPdf: TBytes; out XmlName: string;
  out Msgs: TAbMessages): TAbResult;
var
  pi, vi: TEInvoiceInfo;
  m: TAbMessages;
  r: TAbResult;
  i: Integer;
begin
  OutPdf := nil;
  XmlName := '';
  Msgs := nil;

  try
    r := Info(Pdf, pi, m);

    if pi.Container = eicontXML then begin
      AddMsg(Msgs, abError, 'STRIP-NOT-PDF', 'The input is XML, not a PDF: there is nothing to remove');
      exit(abUnsupported);
    end;

    if (pi.Container <> eicontPDF) or (r in [abBrokenPDF, abEncrypted]) then begin
      Msgs := m;
      exit(r);
    end;

    if pi.InvoiceFileName = '' then begin
      Msgs := m;
      exit(abNoInvoice);
    end;

    for i := 0 to High(m) do begin
      if m[i].Code = 'PDF-XREF' then begin
        AddMsg(Msgs, abError, 'STRIP-BROKEN',
          'The PDF structure is broken, an update cannot be appended safely');
        exit(abBrokenPDF);
      end;
    end;

    r := StripInvoice(Pdf, pi.InvoiceFileName, OutPdf, Msgs);
    if r <> abOK then begin
      OutPdf := nil;
      exit(r);
    end;

    // read the result back: exactly one attachment less
    r := Info(OutPdf, vi, m);
    if not (r in [abOK, abNoInvoice]) or (Length(vi.Attachments) <> Length(pi.Attachments) - 1) then begin
      OutPdf := nil;
      AddMsg(Msgs, abError, 'STRIP-VERIFY', 'The generated PDF fails the self-check (please report)');
      exit(abInternalError);
    end;

    if r = abOK then begin
      AddMsg(Msgs, abWarning, 'STRIP-ANOTHER',
        Format('The PDF contains another invoice file (%s)', [vi.InvoiceFileName]));
    end;

    XmlName := pi.InvoiceFileName;
    result := abOK;
  except
    on e: Exception do begin
      OutPdf := nil;
      AddMsg(Msgs, abError, 'INTERNAL', 'Internal error: %s', [e.Message]);
      result := abInternalError;
    end;
  end;
end;

class function TAbdecker.Strip(const PdfFile, OutFile: string; out XmlName: string;
  out Msgs: TAbMessages): TAbResult;
var
  pdf, res: TBytes;
begin
  Msgs := nil;
  XmlName := '';
  if not ReadAllBytes(PdfFile, pdf, Msgs) then exit(abFileError);
  result := Strip(pdf, res, XmlName, Msgs);
  if (result = abOK) and not WriteAllBytes(OutFile, res, Msgs) then result := abFileError;
end;

{ How many of the files have this name and source }
function FileCount(const Files: TEInvoiceFiles; const Name: string; Source: TEInvoiceFileSource): Integer;
var
  i: Integer;
begin
  result := 0;

  for i := 0 to High(Files) do begin
    if (Files[i].Source = Source) and (Files[i].Name = Name) then Inc(result);
  end;
end;

class function TAbdecker.Attach(const Xml: TBytes; const Docs: TEInvoiceDocuments;
  out OutXml: TBytes; out Msgs: TAbMessages): TAbResult;
var
  differs: Boolean;
  inv, back: TEInvoice;
  m: TAbMessages;
  r: TAbResult;
  d: TEInvoiceDocuments;
  i, j, n, k: Integer;
  ok: Boolean;
  x, newXml: TBytes;
  xmlName, xmlName2: string;
  files, back2: TEInvoiceFiles;
begin
  OutXml := nil;
  Msgs := nil;

  try
    r := Load(Xml, inv, m);

    if (r = abOK) and (inv.Info.Container = eicontPDF) then begin
      // the invoice inside the PDF: the documents go into its XML, and the
      // changed XML in place of the old one (name, relationship, XMP stay)
      r := ExtractXML(Xml, x, xmlName, m);
      if r <> abOK then begin
        Msgs := m;
        exit(r);
      end;

      r := Attach(x, Docs, newXml, m);
      Msgs := Concat(Msgs, m);
      if r <> abOK then exit(r);
      r := Attachments(Xml, files, m);
      k := -1;

      for i := 0 to High(files) do begin
        if files[i].IsInvoice and (files[i].Name = xmlName) then k := i;
      end;

      if (r <> abOK) or (k < 0) then begin
        AddMsg(Msgs, abError, 'ATTACH-POSITION', 'The invoice XML cannot be found in the PDF (please report)');
        exit(abInternalError);
      end;

      r := ReplaceEmbeddedFile(Xml, k, xmlName, newXml, 'ATTACH', 'the previous invoice XML', OutXml, Msgs);
      if r <> abOK then begin
        OutXml := nil;
        exit(r);
      end;

      // read back: the new XML under the same name, the embedded files all
      // there, the new documents in addition
      ok := (ExtractXML(OutXml, x, xmlName2, m) = abOK) and (xmlName2 = xmlName) and SameBytes(x, newXml) and
        (Attachments(OutXml, back2, m) = abOK) and (Length(back2) = Length(files) + Length(Docs));

      if ok then begin
        for i := 0 to High(files) do begin
          if files[i].Source = eisrcPDF then begin
            ok := ok and (FileCount(back2, files[i].Name, eisrcPDF) = FileCount(files, files[i].Name, eisrcPDF));
          end;
        end;
      end;

      if not ok then begin
        OutXml := nil;
        AddMsg(Msgs, abError, 'ATTACH-VERIFY', 'The changed PDF fails the self-check (please report)');
        exit(abInternalError);
      end;

      exit(abOK);
    end;

    if r <> abOK then begin
      Msgs := m;
      exit(r);
    end;

    if not (inv.Info.Syntax in [eisynCII, eisynUBLInvoice, eisynUBLCreditNote]) then begin
      AddMsg(Msgs, abError, 'ATTACH-SYNTAX', 'Only CII and UBL invoices can be changed, not ZUGFeRD 1.0');
      exit(abUnsupported);
    end;

    if (inv.Info.Syntax = eisynCII) and (inv.Info.Profile in [eiprofMinimum, eiprofBasicWL, eiprofBasic]) then begin
      AddMsg(Msgs, abError, 'ATTACH-PROFILE',
        Format('The profile %s has no attachments (BG-24)', [ProfileName(inv.Info.Profile)]));
      exit(abUnsupported);
    end;

    if (Length(Xml) >= 2) and (((Xml[0] = $FF) and (Xml[1] = $FE)) or ((Xml[0] = $FE) and (Xml[1] = $FF))) then begin
      AddMsg(Msgs, abError, 'ATTACH-UTF16', 'XML in UTF-16 is not supported');
      exit(abUnsupported);
    end;

    if Length(Docs) = 0 then begin
      AddMsg(Msgs, abError, 'ATTACH-NONE', 'No files to attach');
      exit(abUnsupported);
    end;

    // defaults and checks for every document
    ok := true;
    d := Copy(Docs, 0, Length(Docs));

    for i := 0 to High(d) do begin
      // the name only, without a path (either slash, on every platform)
      d[i].FileName := Trim(d[i].FileName);
      d[i].FileName := Copy(d[i].FileName, LastDelimiter('/\:', d[i].FileName) + 1, MaxInt);
      d[i].ID := Trim(d[i].ID);
      d[i].Description := Trim(d[i].Description);
      d[i].MimeType := Trim(d[i].MimeType);
      if d[i].ID = '' then d[i].ID := d[i].FileName;
      if d[i].MimeType = '' then d[i].MimeType := MimeForFileName(d[i].FileName);

      if d[i].FileName = '' then begin
        AddMsg(Msgs, abError, 'ATTACH-NAME', 'Every attachment needs a file name');
        ok := false;
        continue;
      end;

      if d[i].MimeType = '' then begin
        AddMsg(Msgs, abError, 'ATTACH-TYPE', Format('"%s": this file type is not allowed in e-invoices ' +
          '(allowed: %s)', [d[i].FileName, AllowedMimeList]));
        ok := false;
      end else if not AllowedMime(d[i].MimeType) then begin
        AddMsg(Msgs, abError, 'ATTACH-TYPE', Format('"%s": the MIME type %s is not allowed in e-invoices ' +
          '(allowed: %s)', [d[i].FileName, d[i].MimeType, AllowedMimeList]));
        ok := false;
      end;

      if Length(d[i].Content) = 0 then begin
        AddMsg(Msgs, abError, 'ATTACH-EMPTY', Format('"%s" is empty', [d[i].FileName]));
        ok := false;
      end;

      for j := 0 to High(inv.Documents) do begin
        if SameText(inv.Documents[j].ID, d[i].ID) or SameText(inv.Documents[j].FileName, d[i].FileName) then begin
          AddMsg(Msgs, abError, 'ATTACH-EXISTS',
            Format('The invoice already has an attachment "%s"', [d[i].FileName]));
          ok := false;
          break;
        end;
      end;

      for j := 0 to i - 1 do begin
        if SameText(d[j].ID, d[i].ID) or SameText(d[j].FileName, d[i].FileName) then begin
          AddMsg(Msgs, abError, 'ATTACH-EXISTS', Format('"%s" is given twice', [d[i].FileName]));
          ok := false;
          break;
        end;
      end;
    end;

    if not ok then exit(abUnsupported);

    r := InsertDocuments(Xml, inv.Info.Syntax, d, OutXml, Msgs);
    if r <> abOK then begin
      OutXml := nil;
      exit(r);
    end;

    OutXml := XmlMark(OutXml);

    // read the result back: the old documents plus exactly the new ones
    ok := (Load(OutXml, back, m) = abOK) and
      (Length(back.Documents) = Length(inv.Documents) + Length(d));
    n := Length(inv.Documents);

    if ok then begin
      for i := 0 to High(d) do begin
        differs := (back.Documents[n + i].ID <> d[i].ID) or (back.Documents[n + i].FileName <> d[i].FileName) or
          (back.Documents[n + i].MimeType <> d[i].MimeType) or
          (back.Documents[n + i].Description <> d[i].Description) or
          not SameBytes(back.Documents[n + i].Content, d[i].Content);
        if differs then ok := false;
      end;
    end;

    if not ok then begin
      OutXml := nil;
      AddMsg(Msgs, abError, 'ATTACH-VERIFY', 'The changed XML fails the self-check (please report)');
      exit(abInternalError);
    end;

    result := abOK;
  except
    on e: Exception do begin
      OutXml := nil;
      AddMsg(Msgs, abError, 'INTERNAL', 'Internal error: %s', [e.Message]);
      result := abInternalError;
    end;
  end;
end;

class function TAbdecker.Attach(const XmlFile: string; const Files: array of string;
  const OutFile: string; out Msgs: TAbMessages): TAbResult;
var
  xml, res: TBytes;
  d: TEInvoiceDocuments;
  i: Integer;
begin
  Msgs := nil;
  if not ReadAllBytes(XmlFile, xml, Msgs) then exit(abFileError);
  SetLength(d, Length(Files));

  for i := 0 to High(Files) do begin
    d[i] := Default(TEInvoiceDocument);
    d[i].FileName := Files[i];  // Attach drops the path
    if not ReadAllBytes(Files[i], d[i].Content, Msgs) then exit(abFileError);
  end;

  result := Attach(xml, d, res, Msgs);
  if (result = abOK) and not WriteAllBytes(OutFile, res, Msgs) then result := abFileError;
end;

{ First line in which two model dumps differ, '' if they are the same }
function ModelDiff(const a, b: TEInvoice): string;
var
  la, lb: TStringList;
  i: Integer;
begin
  result := '';
  la := TStringList.Create;
  lb := TStringList.Create;

  try
    DumpModel(a, false, false, la);
    DumpModel(b, false, false, lb);

    for i := 0 to la.Count - 1 do begin
      if (i >= lb.Count) or (la[i] <> lb[i]) then exit(la[i]);
    end;

    if lb.Count > la.Count then result := lb[la.Count];
  finally
    lb.Free;
    la.Free;
  end;
end;

class function TAbdecker.Detach(const Data: TBytes; Index: Integer; out OutData: TBytes;
  out Name: string; out Msgs: TAbMessages): TAbResult;
var
  files, back: TEInvoiceFiles;
  f: TEInvoiceFile;
  inv, expected, after: TEInvoice;
  m: TAbMessages;
  r: TAbResult;
  i, d, k, pdfFiles: Integer;
  ok: Boolean;
  xml, newXml: TBytes;
  xmlName, xmlName2: string;
begin
  OutData := nil;
  Name := '';
  Msgs := nil;

  try
    r := Attachments(Data, files, m);
    if r <> abOK then begin
      Msgs := m;
      exit(r);
    end;

    if (Index < 0) or (Index > High(files)) then begin
      AddMsg(Msgs, abError, 'DETACH-INDEX', Format('There is no such attachment (attachments: %d)',
        [Length(files)]));
      exit(abUnsupported);
    end;

    f := files[Index];
    Name := f.Name;
    if Name = '' then Name := f.ID;
    pdfFiles := 0;

    for i := 0 to High(files) do begin
      if files[i].Source = eisrcPDF then Inc(pdfFiles);
    end;

    if f.IsInvoice then begin
      AddMsg(Msgs, abError, 'DETACH-INVOICE',
        Format('"%s" is the invoice XML of the PDF; it is removed with strip', [Name]));
      exit(abUnsupported);
    end;

    if f.Source = eisrcPDF then begin
      // the embedded files come first in the list, in the order of the PDF
      r := RemoveEmbeddedFile(Data, Index, f.Name, OutData, Msgs);
      if r <> abOK then begin
        OutData := nil;
        exit(r);
      end;

      // read back: exactly this file less, the invoice (if any) still there
      ok := (Attachments(OutData, back, m) = abOK) and (Length(back) = Length(files) - 1) and
        (FileCount(back, f.Name, eisrcPDF) = FileCount(files, f.Name, eisrcPDF) - 1);

      for i := 0 to High(files) do begin
        if files[i].IsInvoice then ok := ok and (FileCount(back, files[i].Name, eisrcPDF) > 0);
      end;
    end else begin
      r := Load(Data, inv, m);

      if (r = abOK) and (inv.Info.Container = eicontPDF) then begin
        // a BG-24 document of the invoice inside the PDF: out of the XML, and
        // the changed XML in place of the old one (name, relationship, XMP stay)
        r := ExtractXML(Data, xml, xmlName, m);
        if r <> abOK then begin
          Msgs := m;
          exit(r);
        end;

        r := Detach(xml, Index - pdfFiles, newXml, xmlName2, m);
        Msgs := Concat(Msgs, m);
        if r <> abOK then exit(r);
        k := -1;

        for i := 0 to High(files) do begin
          if files[i].IsInvoice and (files[i].Name = xmlName) then k := i;
        end;

        if k < 0 then begin
          AddMsg(Msgs, abError, 'DETACH-POSITION', 'The invoice XML cannot be found in the PDF (please report)');
          exit(abInternalError);
        end;

        r := ReplaceEmbeddedFile(Data, k, xmlName, newXml, 'DETACH', 'the previous invoice XML', OutData, Msgs);
        if r <> abOK then begin
          OutData := nil;
          exit(r);
        end;

        // read back: the new XML under the same name, the embedded files all
        // there, one BG-24 document less
        ok := (ExtractXML(OutData, xml, xmlName2, m) = abOK) and (xmlName2 = xmlName) and SameBytes(xml, newXml) and
          (Attachments(OutData, back, m) = abOK) and (Length(back) = Length(files) - 1);

        if ok then begin
          for i := 0 to High(files) do begin
            if files[i].Source = eisrcPDF then begin
              ok := ok and (FileCount(back, files[i].Name, eisrcPDF) = FileCount(files, files[i].Name, eisrcPDF));
            end;
          end;
        end;
      end else begin
        if r <> abOK then begin
          Msgs := m;
          exit(r);
        end;

        if not (inv.Info.Syntax in [eisynCII, eisynUBLInvoice, eisynUBLCreditNote]) then begin
          AddMsg(Msgs, abError, 'DETACH-SYNTAX', 'Only CII and UBL invoices can be changed, not ZUGFeRD 1.0');
          exit(abUnsupported);
        end;

        if (Length(Data) >= 2) and (((Data[0] = $FF) and (Data[1] = $FE)) or ((Data[0] = $FE) and (Data[1] = $FF))) then begin
          AddMsg(Msgs, abError, 'DETACH-UTF16', 'XML in UTF-16 is not supported');
          exit(abUnsupported);
        end;

        d := DocumentIndex(inv, Index - pdfFiles);
        if d < 0 then begin
          AddMsg(Msgs, abError, 'DETACH-POSITION', 'The attachment cannot be found in the invoice (please report)');
          exit(abInternalError);
        end;

        r := RemoveDocument(Data, inv.Info.Syntax, d, OutData, Msgs);
        if r <> abOK then begin
          OutData := nil;
          exit(r);
        end;

        OutData := XmlMark(OutData);

        // read back: the same invoice without this document
        expected := inv;
        SetLength(expected.Documents, Length(inv.Documents) - 1);

        for i := 0 to High(expected.Documents) do begin
          if i < d then begin
            expected.Documents[i] := inv.Documents[i];
          end else begin
            expected.Documents[i] := inv.Documents[i + 1];
          end;
        end;
        ok := (Load(OutData, after, m) = abOK) and (ModelDiff(expected, after) = '') and
          (Length(after.Documents) = Length(expected.Documents));

        if ok then begin
          for i := 0 to High(after.Documents) do begin
            if not SameBytes(after.Documents[i].Content, expected.Documents[i].Content) then ok := false;
          end;
        end;
      end;
    end;

    if not ok then begin
      OutData := nil;
      AddMsg(Msgs, abError, 'DETACH-VERIFY', 'The changed file fails the self-check (please report)');
      exit(abInternalError);
    end;

    result := abOK;
  except
    on e: Exception do begin
      OutData := nil;
      AddMsg(Msgs, abError, 'INTERNAL', 'Internal error: %s', [e.Message]);
      result := abInternalError;
    end;
  end;
end;

class function TAbdecker.Detach(const InFile: string; Index: Integer; const OutFile: string;
  out Name: string; out Msgs: TAbMessages): TAbResult;
var
  data, res: TBytes;
begin
  Msgs := nil;
  Name := '';
  if not ReadAllBytes(InFile, data, Msgs) then exit(abFileError);
  result := Detach(data, Index, res, Name, Msgs);
  if (result = abOK) and not WriteAllBytes(OutFile, res, Msgs) then result := abFileError;
end;

class function TAbdecker.WriteCII(const Inv: TEInvoice; out Xml: TBytes;
  out Report: TAbCheckReport): TAbResult;
var
  data: TBytes;
  back: TEInvoice;
  m: TAbMessages;
  diff: string;
  i: Integer;
begin
  Xml := nil;
  Report := Default(TAbCheckReport);

  try
    data := XmlMark(CiiFromModel(Inv));

    // control characters are not allowed in XML 1.0 (CR is written as &#13;)
    for i := 0 to High(data) do begin
      if (data[i] < $20) and (data[i] <> $09) and (data[i] <> $0A) then begin
        AddMsg(Report.Messages, abError, 'CII-CHAR',
          'The invoice contains control characters, which XML does not allow');
        CountMessages(Report);
        exit(abUnsupported);
      end;
    end;

    // read back: the same model, else it is a bug of the writer
    result := Load(data, back, m);

    if result = abOK then begin
      diff := ModelDiff(Inv, back);
    end else begin
      diff := ResultText(result);
    end;

    if diff <> '' then begin
      AddMsg(Report.Messages, abError, 'CII-VERIFY',
        Format('The written CII fails the self-check (please report): %s', [diff]));
      CountMessages(Report);
      exit(abInternalError);
    end;

    // check what the receiver will read
    Check(back, Report);
    Report.Messages := Concat(m, Report.Messages);
    CountMessages(Report);
    Xml := data;
    result := abOK;
  except
    on e: Exception do begin
      Xml := nil;
      AddMsg(Report.Messages, abError, 'INTERNAL', 'Internal error: %s', [e.Message]);
      CountMessages(Report);
      result := abInternalError;
    end;
  end;
end;

class function TAbdecker.InvoiceFromJson(const Json: TBytes; const Options: TAbJsonOptions;
  out Inv: TEInvoice; out Msgs: TAbMessages): TAbResult;
begin
  Inv := Default(TEInvoice);
  Msgs := nil;

  try
    result := ReadInvoiceJson(Json, Options, Inv, Msgs);
  except
    on e: Exception do begin
      Inv := Default(TEInvoice);
      AddMsg(Msgs, abError, 'INTERNAL', 'Internal error: %s', [e.Message]);
      result := abInternalError;
    end;
  end;
end;

class function TAbdecker.VarsFromJson(const Json: TBytes; out Vars: TAbStrings;
  out Msgs: TAbMessages): TAbResult;
begin
  Vars := nil;
  Msgs := nil;

  try
    result := ReadVarsJson(Json, Vars, Msgs);
  except
    on e: Exception do begin
      Vars := nil;
      AddMsg(Msgs, abError, 'INTERNAL', 'Internal error: %s', [e.Message]);
      result := abInternalError;
    end;
  end;
end;

class function TAbdecker.ToHtml(const Inv: TEInvoice; const Options: TAbHtmlOptions; out Html: string;
  const Blocks: string): TAbResult;
var
  list: THtmlBlocks;
  rep: TAbCheckReport;
begin
  Html := '';
  if not ValidHtmlOptions(Options) then exit(abUnsupported);
  if not ParseHtmlBlocks(Blocks, list) then exit(abUnsupported);
  rep := Default(TAbCheckReport);

  if HasHtmlBlock(list, hbCheck) then begin
    Check(Inv, rep);
  end;

  result := ToHtml(Inv, rep, Options, Html, Blocks);
end;

class function TAbdecker.ToHtml(const Inv: TEInvoice; const Report: TAbCheckReport; const Options: TAbHtmlOptions;
  out Html: string; const Blocks: string): TAbResult;
var
  list: THtmlBlocks;
begin
  Html := '';
  if not ValidHtmlOptions(Options) then exit(abUnsupported);
  if not ParseHtmlBlocks(Blocks, list) then exit(abUnsupported);

  try
    Html := InvoiceHtml(Inv, Report, Options, list);
    result := abOK;
  except
    on e: Exception do begin
      Html := '';
      result := abInternalError;
    end;
  end;
end;

class function TAbdecker.GiroCode(const Inv: TEInvoice): string;
begin
  result := PaymentInfo(Inv).Code;
end;

class function TAbdecker.QrCodeSvg(const Text: string): string;
var
  qr: TQrCode;
begin
  if QrEncode(Utf8Bytes(Text), qr) then begin
    result := QrSvg(qr);
  end else begin
    result := '';
  end;
end;

function TAbCheckReport.Failed(MinSeverity: TAbSeverity): Boolean;
begin
  case MinSeverity of
    abError: result := Errors > 0;
    abWarning: result := (Errors > 0) or (Warnings > 0);
  else
    result := Length(Messages) > 0;
  end;
end;

function TAbAsXRechnung.Passes(MinSeverity: TAbSeverity): Boolean;
begin
  if not Checked then exit(false);

  case MinSeverity of
    abError: result := Errors = 0;
    abWarning: result := (Errors = 0) and (Warnings = 0);
  else
    result := Length(Messages) = 0;
  end;
end;

function TAbCheckReport.Summary: TAbCheckSummary;
var
  i: Integer;
begin
  result := acsNone;

  for i := 0 to High(Messages) do begin
    case Messages[i].Level of
      abError: exit(acsMajor);
      abWarning: result := acsMinor;
    end;
  end;
end;

function TAbMessage.Level: TAbSeverity;
begin
  result := Severity;
  if Relaxed and (result > abInfo) then result := Pred(result);
end;

class function TAbdecker.SummaryCode(s: TAbCheckSummary): string;
begin
  case s of
    acsNone: result := 'none';
    acsMinor: result := 'minor';
  else
    result := 'major';
  end;
end;

function IsEnglish(const Lang: string): Boolean;
begin
  result := (Lang <> '') and (Lang <> 'de');
end;

class function TAbdecker.MessageText(const m: TAbMessage; const Lang: string): string;
var
  i: Integer;
  tail: string;
begin
  i := CodeTextIndex(m.Code);

  if i >= 0 then begin
    if IsEnglish(Lang) then result := FillArgs(CodeTexts[i].En, m.Args)
    else result := FillArgs(CodeTexts[i].De, m.Args);
    if result <> '' then exit;
  end;

  result := m.Text;
  tail := ' [' + m.Detail + ']';
  if (m.Detail <> '') and (Length(result) > Length(tail)) and
    (Copy(result, Length(result) - Length(tail) + 1, MaxInt) = tail) then
  begin
    SetLength(result, Length(result) - Length(tail));
  end;
end;

class function TAbdecker.MessageHint(const m: TAbMessage; const Lang: string): string;
var
  i: Integer;
begin
  result := '';
  i := CodeTextIndex(m.Code);
  if (i >= 0) and (CodeTexts[i].Hint <> '') then result := HintText(CodeTexts[i].Hint, Lang);
end;

class function TAbdecker.MessageGroup(const m: TAbMessage): string;
var
  i: Integer;
begin
  i := CodeTextIndex(m.Code);
  if i >= 0 then exit(CodeTexts[i].Group);
  if m.Origin = aboFile then result := 'file' else result := 'form';
end;

class function TAbdecker.MessageFields(const m: TAbMessage): string;
var
  i: Integer;
begin
  result := '';

  if Length(m.Fields) > 0 then begin
    for i := 0 to High(m.Fields) do begin
      if i > 0 then result := result + ', ';
      result := result + m.Fields[i];
    end;
    exit;
  end;

  i := CodeTextIndex(m.Code);
  if i >= 0 then result := CodeTexts[i].Fields;
end;

class procedure TAbdecker.AddJsonPaths(var Msgs: TAbMessages);
var
  i: Integer;
begin
  for i := 0 to High(Msgs) do begin
    if Length(Msgs[i].Paths) = 0 then Msgs[i].Paths := PathsOfFields(Msgs[i].Fields, Msgs[i].Line);
  end;
end;

{ a number like 12.50 or -3.5 in a detail, maybe followed by , ; : % ) }
function IsDecimalToken(const t: string): Boolean;
var
  i, n, dot: Integer;
begin
  n := Length(t);
  while (n > 0) and ((t[n] = ',') or (t[n] = ';') or (t[n] = ':') or (t[n] = '%') or (t[n] = ')')) do Dec(n);
  i := 1;
  if (n > 0) and (t[1] = '-') then i := 2;
  dot := 0;
  result := False;
  if i > n then exit;
  while i <= n do begin
    if t[i] = '.' then begin
      if (dot > 0) then exit;
      dot := i;
    end
    else if (t[i] < '0') or (t[i] > '9') then exit;
    Inc(i);
  end;
  result := (dot > 1) and (dot < n) and (t[dot - 1] >= '0') and (t[dot - 1] <= '9');
end;

function GermanDetail(const s: string): string;
var
  t, tok, prev: string;
  i, j: Integer;
begin
  t := StringReplace(s, 'line #', 'Position Nr. ', [rfReplaceAll]);
  t := StringReplace(t, 'line ', 'Position ', [rfReplaceAll]);
  t := StringReplace(t, ', expected ', '; erwartet ', [rfReplaceAll]);
  t := StringReplace(t, ', sum = ', '; Summe ', [rfReplaceAll]);
  t := StringReplace(t, 'amount ', 'Betrag ', [rfReplaceAll]);
  if (Length(t) > 8) and (Copy(t, Length(t) - 7, 8) = ' missing') then
    t := Copy(t, 1, Length(t) - 8) + ' fehlt';

  // decimal commas, not in the number of a line (Position 1.2)
  result := '';
  prev := '';
  i := 1;
  while i <= Length(t) do begin
    if t[i] = ' ' then begin
      result := result + ' ';
      Inc(i);
      continue;
    end;
    j := i;
    while (j <= Length(t)) and (t[j] <> ' ') do Inc(j);
    tok := Copy(t, i, j - i);
    if IsDecimalToken(tok) and (prev <> 'Position') and (prev <> 'Nr.') then
      tok := StringReplace(tok, '.', ',', []);
    result := result + tok;
    prev := tok;
    i := j;
  end;
end;

class function TAbdecker.MessageDetail(const m: TAbMessage; const Lang: string): string;
begin
  if IsEnglish(Lang) then result := m.Detail else result := GermanDetail(m.Detail);
end;

class function TAbdecker.Phrase(const Key: string; const Lang: string): string;
begin
  result := PhraseText(Key, Lang);
end;

class function TAbdecker.InfoToJson(const FileName: string; r: TAbResult;
  const AInfo: TEInvoiceInfo; const Msgs: TAbMessages; const Lang: string): string;
begin
  result := InfoJson(FileName, r, AInfo, Msgs, Lang);
end;

class function TAbdecker.CheckToJson(const FileName: string; r: TAbResult;
  const Inv: TEInvoice; const Report: TAbCheckReport; WithRules: Boolean; const Lang: string): string;
begin
  result := CheckJson(FileName, r, Inv, Report, WithRules, Lang);
end;

class function TAbdecker.AttachmentsToJson(const FileName: string; r: TAbResult;
  const Files: TEInvoiceFiles; const Msgs: TAbMessages; WithContent: Boolean; const Lang: string): string;
begin
  result := AttachmentsJson(FileName, r, Files, Msgs, WithContent, Lang);
end;

class function TAbdecker.InvoiceToJson(const FileName: string; r: TAbResult;
  const Inv: TEInvoice; const Msgs: TAbMessages; const Lang: string): string;
begin
  result := InvoiceJson(FileName, r, Inv, Msgs, Lang);
end;

class function TAbdecker.Attachments(const FileName: string; out Files: TEInvoiceFiles;
  out Msgs: TAbMessages): TAbResult;
var
  data: TBytes;
  m: TAbMessages;
begin
  m := nil;
  Files := nil;

  if not ReadAllBytes(FileName, data, m) then begin
    Msgs := m;
    exit(abFileError);
  end;

  result := Attachments(data, Files, Msgs);
end;

class function TAbdecker.Attachments(const Data: TBytes; out Files: TEInvoiceFiles;
  out Msgs: TAbMessages): TAbResult;
begin
  Files := nil;
  Msgs := nil;

  try
    result := ReadAttachments(Data, Files, Msgs);
  except
    on e: Exception do begin
      AddMsg(Msgs, abError, 'INTERNAL', 'Internal error: %s', [e.Message]);
      result := abInternalError;
    end;
  end;
end;

class function TAbdecker.MessagesToJson(r: TAbResult; const Msgs: TAbMessages; const Lang: string): string;
begin
  result := MessagesJson(ResultCodes[r], Msgs, Lang);
end;

class function TAbdecker.MessagesToJson(const AResult: string; const Msgs: TAbMessages;
  const Lang: string): string;
begin
  result := MessagesJson(AResult, Msgs, Lang);
end;

class function TAbdecker.ResultCode(r: TAbResult): string;
begin
  result := ResultCodes[r];
end;

class function TAbdecker.SyntaxCode(s: TEInvoiceSyntax): string;
begin
  result := SyntaxCodes[s];
end;

class function TAbdecker.ProfileCode(p: TEInvoiceProfile): string;
begin
  result := ProfileCodes[p];
end;

class function TAbdecker.ContainerCode(c: TEInvoiceContainer): string;
begin
  result := ContainerCodes[c];
end;

class function TAbdecker.SeverityCode(s: TAbSeverity): string;
begin
  result := SeverityCodes[s];
end;

class function TAbdecker.OriginCode(o: TAbOrigin): string;
begin
  result := OriginCodes[o];
end;

class function TAbdecker.RuleStatusCode(s: TAbRuleStatus): string;
begin
  result := RuleStatusCodes[s];
end;

class function TAbdecker.ResultText(r: TAbResult): string;
begin
  case r of
    abOK: result := 'OK';
    abNoInvoice: result := 'No e-invoice found';
    abUnknownFormat: result := 'Unknown format';
    abFileError: result := 'File error';
    abBrokenPDF: result := 'Broken PDF';
    abBrokenXML: result := 'Broken XML';
    abEncrypted: result := 'PDF is encrypted';
    abUnsupported: result := 'Not supported';
    abInvalidData: result := 'Invalid invoice data';
  else
    result := 'Internal error';
  end;
end;

class function TAbdecker.SyntaxName(s: TEInvoiceSyntax): string;
begin
  case s of
    eisynCII: result := 'UN/CEFACT CII';
    eisynUBLInvoice: result := 'UBL Invoice';
    eisynUBLCreditNote: result := 'UBL CreditNote';
    eisynZUGFeRD1: result := 'ZUGFeRD 1.0';
  else
    result := 'unknown';
  end;
end;

class function TAbdecker.ProfileName(p: TEInvoiceProfile): string;
begin
  case p of
    eiprofMinimum: result := 'MINIMUM';
    eiprofBasicWL: result := 'BASIC WL';
    eiprofBasic: result := 'BASIC';
    eiprofComfort: result := 'COMFORT';
    eiprofEN16931: result := 'EN 16931';
    eiprofExtended: result := 'EXTENDED';
    eiprofXRechnung: result := 'XRECHNUNG';
    eiprofPeppol: result := 'Peppol BIS Billing';
  else
    result := 'unknown';
  end;
end;

class function TAbdecker.TypeCodeName(const Code: string): string;
begin
  if Code = '380' then result := 'Invoice'
  else if Code = '381' then result := 'Credit note'
  else if Code = '384' then result := 'Corrected invoice'
  else if Code = '389' then result := 'Self-billed invoice'
  else if Code = '326' then result := 'Partial invoice'
  else if Code = '386' then result := 'Prepayment invoice'
  else if Code = '875' then result := 'Partial construction invoice'
  else if Code = '876' then result := 'Partial final construction invoice'
  else if Code = '877' then result := 'Final construction invoice'
  else if Code = '751' then result := 'Invoice information'
  else result := '';
end;

{$IFDEF FPC}
initialization
  // string holds UTF-8 under FPC: conversions (literals, UnicodeString) must
  // use UTF-8, not the system code page. This acts on the whole program, as
  // LazUTF8 does in Lazarus programs (which therefore see no change). On
  // Unix, cwstring (above) does the conversions.
  SetMultiByteConversionCodePage(CP_UTF8);
  DefaultSystemCodePage := CP_UTF8;
{$ENDIF}
end.

