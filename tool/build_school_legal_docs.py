#!/usr/bin/env python3
"""Build the Kontaa school agreement and terms and conditions PDFs.

Run with a Python environment that has reportlab installed:
    /tmp/opencode/pdfvenv/bin/python tool/build_school_legal_docs.py
"""

from __future__ import annotations

from pathlib import Path

from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER, TA_LEFT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen import canvas as pdfcanvas
from reportlab.platypus import (
    BaseDocTemplate,
    Frame,
    Image,
    KeepTogether,
    NextPageTemplate,
    PageBreak,
    PageTemplate,
    Paragraph,
    Spacer,
    Table,
    TableStyle,
)

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "assets" / "legal"
LOGO = ROOT / "branding" / "promo" / "kontaa-logo.png"

PRIMARY = colors.HexColor("#0D00FF")
PRIMARY_DARK = colors.HexColor("#0500A6")
GREEN = colors.HexColor("#72BA1D")
ACCENT = colors.HexColor("#F9A825")
INK = colors.HexColor("#111111")
BODY = colors.HexColor("#333333")
MUTED = colors.HexColor("#626B7A")
PAPER = colors.HexColor("#F5F7FB")
BORDER = colors.HexColor("#DDE2EC")
TINT = colors.HexColor("#EEF0FF")
GREEN_TINT = colors.HexColor("#F2F8E9")

VERSION = "Version 1.0  ·  October 2026"
SITE = "kontaa.service.kaascan.com"

PAGE_W, PAGE_H = A4
MARGIN_X = 19 * mm
MARGIN_BOTTOM = 18 * mm
CONTENT_W = PAGE_W - 2 * MARGIN_X
BANNER_H = 53 * mm
FIRST_TOP = PAGE_H - BANNER_H - 8 * mm
LATER_TOP = PAGE_H - 29 * mm

pdfmetrics.registerFont(TTFont("Gilroy", str(ROOT / "fonts" / "truetype" / "Gilroy-Light.ttf")))
pdfmetrics.registerFont(TTFont("Gilroy-Bold", str(ROOT / "fonts" / "truetype" / "Gilroy-ExtraBold.ttf")))
pdfmetrics.registerFontFamily(
    "Gilroy", normal="Gilroy", bold="Gilroy-Bold", italic="Gilroy", boldItalic="Gilroy-Bold"
)

ss = getSampleStyleSheet()

body = ParagraphStyle(
    "Body", parent=ss["BodyText"], fontName="Gilroy", fontSize=9.5, leading=14.1,
    textColor=BODY, spaceAfter=5.5, alignment=TA_LEFT,
)
body_tight = ParagraphStyle("BodyTight", parent=body, spaceAfter=3)
small = ParagraphStyle("Small", parent=body, fontSize=8.3, leading=11.4, textColor=MUTED)
kicker = ParagraphStyle(
    "Kicker", parent=body, fontName="Gilroy-Bold", fontSize=7.8, leading=10,
    textColor=GREEN, spaceAfter=3,
)
h2 = ParagraphStyle(
    "H2", parent=body, fontName="Gilroy-Bold", fontSize=12, leading=15,
    textColor=PRIMARY, spaceBefore=10, spaceAfter=4.5, keepWithNext=True,
)
bullet = ParagraphStyle(
    "Bullet", parent=body, leftIndent=11, bulletIndent=1, spaceAfter=3.2,
    bulletFontName="Helvetica", bulletFontSize=7.5, bulletColor=GREEN,
)
callout_title = ParagraphStyle(
    "CalloutTitle", parent=body, fontName="Gilroy-Bold", fontSize=9.2, leading=12,
    textColor=INK, spaceAfter=2,
)
callout_body = ParagraphStyle(
    "CalloutBody", parent=body, fontSize=8.9, leading=12.6, textColor=BODY, spaceAfter=0,
)
label_style = ParagraphStyle(
    "Label", parent=body, fontName="Gilroy-Bold", fontSize=8, leading=11,
    textColor=MUTED, spaceAfter=0,
)
value_style = ParagraphStyle(
    "Value", parent=body, fontName="Gilroy-Bold", fontSize=9.3, leading=12.5,
    textColor=INK, spaceAfter=0,
)
fact_head = ParagraphStyle(
    "FactHead", parent=body, fontName="Gilroy-Bold", fontSize=7.3, leading=9.4,
    textColor=GREEN, spaceAfter=2.5,
)
fact_body = ParagraphStyle(
    "FactBody", parent=body, fontSize=8.2, leading=10.8, textColor=INK, spaceAfter=0,
)
sig_head = ParagraphStyle(
    "SigHead", parent=body, fontName="Gilroy-Bold", fontSize=9.4, leading=12,
    textColor=PRIMARY, spaceAfter=1,
)
sig_sub = ParagraphStyle("SigSub", parent=body, fontSize=7.8, leading=10, textColor=MUTED, spaceAfter=0)
sig_label = ParagraphStyle(
    "SigLabel", parent=body, fontSize=7.6, leading=9, textColor=MUTED, spaceAfter=0,
)


def P(text: str, style=body) -> Paragraph:
    return Paragraph(text, style)


def clause(number: int, title: str) -> Paragraph:
    return Paragraph(
        f'<font color="#72BA1D">{number:02d}</font>&nbsp;&nbsp;{title}', h2
    )


def B(items: list[str]) -> list:
    return [Paragraph(item, bullet, bulletText="•") for item in items]


def key_details(rows: list[tuple[str, str]]) -> Table:
    data = [[P(k, label_style), P(v, value_style)] for k, v in rows]
    t = Table(data, colWidths=[48 * mm, CONTENT_W - 48 * mm], hAlign="LEFT")
    t.setStyle(TableStyle([
        ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
        ("LEFTPADDING", (0, 0), (-1, -1), 0),
        ("RIGHTPADDING", (0, 0), (-1, -1), 4),
        ("TOPPADDING", (0, 0), (-1, -1), 3.2),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 3.2),
        ("LINEBELOW", (0, 0), (-1, -2), 0.4, BORDER),
        ("BACKGROUND", (0, 0), (-1, -1), PAPER),
        ("BOX", (0, 0), (-1, -1), 0.4, BORDER),
        ("LINEBEFORE", (0, 0), (0, -1), 2.2, PRIMARY),
        ("LEFTPADDING", (0, 0), (0, -1), 7),
    ]))
    return t


def facts(items: list[tuple[str, str]]) -> Table:
    cells = [[P(h, fact_head), P(t, fact_body)] for h, t in items]
    t = Table([cells], colWidths=[CONTENT_W / len(items)] * len(items), hAlign="LEFT")
    t.setStyle(TableStyle([
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("BACKGROUND", (0, 0), (-1, -1), GREEN_TINT),
        ("LINEABOVE", (0, 0), (-1, 0), 1.6, GREEN),
        ("LEFTPADDING", (0, 0), (-1, -1), 7),
        ("RIGHTPADDING", (0, 0), (-1, -1), 7),
        ("TOPPADDING", (0, 0), (-1, -1), 7),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 7),
    ]))
    return t


def callout(title: str, text: str, kind: str = "note") -> Table:
    palette = {
        "note": (TINT, PRIMARY),
        "tip": (GREEN_TINT, GREEN),
    }
    bg, bar = palette.get(kind, palette["note"])
    t = Table([[[P(title, callout_title), P(text, callout_body)]]], colWidths=[CONTENT_W])
    t.setStyle(TableStyle([
        ("BACKGROUND", (0, 0), (-1, -1), bg),
        ("LINEBEFORE", (0, 0), (0, -1), 2.6, bar),
        ("LEFTPADDING", (0, 0), (-1, -1), 10),
        ("RIGHTPADDING", (0, 0), (-1, -1), 10),
        ("TOPPADDING", (0, 0), (-1, -1), 7),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 7),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
    ]))
    return t


def definition_table(rows: list[tuple[str, str]]) -> Table:
    data = [[P(k, value_style), P(v, body_tight)] for k, v in rows]
    t = Table(data, colWidths=[33 * mm, CONTENT_W - 33 * mm], hAlign="LEFT")
    t.setStyle(TableStyle([
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("LEFTPADDING", (0, 0), (-1, -1), 0),
        ("RIGHTPADDING", (0, 0), (-1, -1), 6),
        ("TOPPADDING", (0, 0), (-1, -1), 3.4),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 3.4),
        ("LINEBELOW", (0, 0), (-1, -2), 0.35, BORDER),
    ]))
    return t


def sig_field(label: str, width: float) -> Table:
    t = Table([[P(label, sig_label), ""]], colWidths=[15 * mm, width - 15 * mm],
              rowHeights=[8 * mm])
    t.setStyle(TableStyle([
        ("VALIGN", (0, 0), (-1, -1), "BOTTOM"),
        ("LEFTPADDING", (0, 0), (0, 0), 0),
        ("LEFTPADDING", (1, 0), (1, 0), 2),
        ("RIGHTPADDING", (0, 0), (-1, -1), 0),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 1),
        ("LINEBELOW", (1, 0), (1, 0), 0.6, colors.HexColor("#9AA3B2")),
    ]))
    return t


def signature_block() -> Table:
    box_w = (CONTENT_W - 6 * mm) / 2
    field_w = box_w - 18

    def column(heading: str, party: str, note: str):
        items = [
            P(heading, sig_head),
            P(party, sig_sub),
            Spacer(1, 6 * mm),
            sig_field("Name", field_w),
            sig_field("Title", field_w),
            sig_field("Signature", field_w),
            sig_field("Date", field_w),
            Spacer(1, 3.5 * mm),
            P(note, small),
        ]
        t = Table([[items]], colWidths=[box_w])
        t.setStyle(TableStyle([
            ("BACKGROUND", (0, 0), (-1, -1), PAPER),
            ("BOX", (0, 0), (-1, -1), 0.4, BORDER),
            ("LINEABOVE", (0, 0), (-1, 0), 2.2, GREEN),
            ("LEFTPADDING", (0, 0), (-1, -1), 9),
            ("RIGHTPADDING", (0, 0), (-1, -1), 9),
            ("TOPPADDING", (0, 0), (-1, -1), 9),
            ("BOTTOMPADDING", (0, 0), (-1, -1), 10),
            ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ]))
        return t

    outer = Table(
        [[column("For and on behalf of the School", "The Licensee named in this Agreement",
                 "Affix the School stamp over the signature."),
          column("For Kontaa", "The Supplier",
                 "Signed by an authorised representative of Kontaa.")]],
        colWidths=[box_w, box_w], hAlign="LEFT",
    )
    outer.setStyle(TableStyle([
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("LEFTPADDING", (0, 0), (0, 0), 0),
        ("LEFTPADDING", (1, 0), (1, 0), 6 * mm),
        ("RIGHTPADDING", (0, 0), (-1, -1), 0),
        ("TOPPADDING", (0, 0), (-1, -1), 0),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 0),
    ]))
    return outer


# ---------------------------------------------------------------------------
# Page decoration
# ---------------------------------------------------------------------------

def draw_banner(canvas, title: str, subtitle: str, label: str):
    canvas.saveState()
    top = PAGE_H
    canvas.setFillColor(PRIMARY)
    canvas.rect(0, top - BANNER_H, PAGE_W, BANNER_H, stroke=0, fill=1)

    # Green geometry echoing the app's top rail and the manual cover.
    canvas.setFillColor(GREEN)
    path = canvas.beginPath()
    path.moveTo(PAGE_W * 0.72, top)
    path.lineTo(PAGE_W, top)
    path.lineTo(PAGE_W, top - BANNER_H * 0.78)
    path.close()
    canvas.drawPath(path, stroke=0, fill=1)

    canvas.setStrokeColor(colors.Color(1, 1, 1, alpha=0.14))
    canvas.setLineWidth(0.7)
    for i in range(4):
        y = top - BANNER_H + 6 * mm + i * 8 * mm
        canvas.line(0, y, PAGE_W, y + 16 * mm)

    badge = 17 * mm
    canvas.setFillColor(colors.white)
    canvas.roundRect(MARGIN_X, top - badge - 9 * mm, badge, badge, 3.2 * mm, stroke=0, fill=1)
    canvas.drawImage(str(LOGO), MARGIN_X + 1.6 * mm, top - badge - 7.4 * mm,
                     badge - 3.2 * mm, badge - 3.2 * mm,
                     preserveAspectRatio=True, anchor="c", mask="auto")

    canvas.setFillColor(GREEN)
    canvas.setFont("Gilroy-Bold", 7.6)
    canvas.drawString(MARGIN_X + badge + 5 * mm, top - 13.5 * mm, label.upper())
    canvas.setFillColor(colors.Color(1, 1, 1, alpha=0.72))
    canvas.setFont("Gilroy", 7.6)
    canvas.drawString(MARGIN_X + badge + 5 * mm, top - 18 * mm, "Kontaa  ·  Rwandan Schools Stock Management")

    canvas.setFillColor(colors.white)
    canvas.setFont("Gilroy-Bold", 20.5)
    canvas.drawString(MARGIN_X, top - 36.5 * mm, title)
    canvas.setFillColor(colors.Color(1, 1, 1, alpha=0.88))
    canvas.setFont("Gilroy", 9.2)
    canvas.drawString(MARGIN_X, top - 44.5 * mm, subtitle)
    canvas.restoreState()


def draw_first(canvas, doc, title, subtitle, label):
    draw_banner(canvas, title, subtitle, label)
    canvas.saveState()
    canvas.setFillColor(MUTED)
    canvas.setFont("Gilroy", 7.4)
    canvas.drawString(MARGIN_X, 11.5 * mm, "Kontaa  ·  School stock, under control.")
    canvas.drawCentredString(PAGE_W / 2, 11.5 * mm, VERSION)
    canvas.restoreState()


def draw_later(canvas, doc, short_title):
    canvas.saveState()
    canvas.drawImage(str(LOGO), MARGIN_X, PAGE_H - 19 * mm, 8.2 * mm, 8.2 * mm,
                     preserveAspectRatio=True, anchor="c", mask="auto")
    canvas.setFillColor(INK)
    canvas.setFont("Gilroy-Bold", 9.8)
    canvas.drawString(MARGIN_X + 11 * mm, PAGE_H - 13.8 * mm, "Kontaa")
    canvas.setFillColor(MUTED)
    canvas.setFont("Gilroy", 7.4)
    canvas.drawString(MARGIN_X + 11 * mm, PAGE_H - 17.6 * mm, short_title)
    canvas.setFillColor(MUTED)
    canvas.setFont("Gilroy", 7.4)
    canvas.drawRightString(PAGE_W - MARGIN_X, PAGE_H - 13.8 * mm, VERSION)
    canvas.drawRightString(PAGE_W - MARGIN_X, PAGE_H - 17.6 * mm, SITE)
    canvas.setStrokeColor(GREEN)
    canvas.setLineWidth(1.1)
    canvas.line(MARGIN_X, PAGE_H - 21.5 * mm, PAGE_W - MARGIN_X, PAGE_H - 21.5 * mm)

    canvas.setStrokeColor(BORDER)
    canvas.setLineWidth(0.5)
    canvas.line(MARGIN_X, 15 * mm, PAGE_W - MARGIN_X, 15 * mm)
    canvas.setFillColor(MUTED)
    canvas.setFont("Gilroy", 7.4)
    canvas.drawString(MARGIN_X, 11.5 * mm, "Kontaa  ·  School stock, under control.")
    canvas.restoreState()


class NumberedCanvas(pdfcanvas.Canvas):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self._saved_page_states = []

    def showPage(self):
        self._saved_page_states.append(dict(self.__dict__))
        self._startPage()

    def save(self):
        total = len(self._saved_page_states)
        for state in self._saved_page_states:
            self.__dict__.update(state)
            self.setFillColor(MUTED)
            self.setFont("Gilroy", 7.4)
            self.drawRightString(
                PAGE_W - MARGIN_X, 11.5 * mm, f"Page {self._pageNumber} of {total}"
            )
            super().showPage()
        super().save()


# ---------------------------------------------------------------------------
# Agreement
# ---------------------------------------------------------------------------

def agreement_story() -> list:
    story: list = []
    story.append(P(
        "This Agreement is made on ______ / ______ / 20______ between the School named "
        "in the details below (the <b>School</b>, <b>you</b>) and Kontaa (the "
        "<b>Supplier</b>, <b>we</b>, <b>us</b>), the provider of the Kontaa school stock "
        "management system.", body))
    story.append(Spacer(1, 3 * mm))
    story.append(key_details([
        ("Agreement reference", "KON-AGR-__________"),
        ("School (the Licensee)", "________________________________________________"),
        ("Licence ID", "KON-______________"),
        ("Plan", "Standard"),
        ("Paid computer seats", "________ seats"),
        ("Phones", "Up to three per paid seat, at no extra cost"),
        ("Term", "12 months, from first activation or the effective date"),
        ("Annual fee", "________________________ RWF, as invoiced"),
        ("Payment terms", "30 days from the invoice date"),
    ]))
    story.append(Spacer(1, 6 * mm))

    story.append(P("01&nbsp;&nbsp;Purpose", h2))
    story.append(P(
        "Kontaa is a software application for managing school stock: inventory, stock "
        "movements, requisitions and approvals, suppliers, reports and staff access. It "
        "runs on the School's computers and can operate without an internet connection. "
        "Under this Agreement we license the Software to the School and provide the "
        "activation, update and support services described below."))

    story.append(P("02&nbsp;&nbsp;Definitions", h2))
    story.append(definition_table([
        ("Software", "The Kontaa desktop application, its updates and its documentation."),
        ("Licence", "The right granted in clause 03 to install and use the Software for the number of Seats purchased."),
        ("Seat", "One licensed computer on which the Software is activated under its own Activation Code."),
        ("Activation Code", "The six-digit code issued for a Seat and bound to a computer when first used."),
        ("Phone", "A mobile device connected to a licensed computer for scanning and stock tasks. A Phone does not use a Seat."),
        ("School Data", "All records the School creates in the Software, including stock, movements, requisitions and user accounts."),
        ("Term", "The period stated in the details above, beginning on first activation or the effective date, whichever is later."),
        ("Update", "A new version of the Software released during the Term."),
    ]))

    story.append(P("03&nbsp;&nbsp;Licence", h2))
    story.append(P(
        "Subject to payment of the fees and to this Agreement, we grant the School a "
        "non-exclusive, non-transferable, revocable licence to install and use the "
        "Software on the number of Seats stated above, for the School's internal "
        "administration."))
    story.append(P(
        "The licence is for the School alone. It does not permit use by another school, "
        "resale, sublicensing, or providing the Software to third parties as a service."))
    story.append(P(
        "Each paid Seat may connect up to three Phones at no extra cost, for staff of the "
        "School acting under its direction. The School may keep a reasonable number of "
        "extra copies for backup and testing, provided they are not used in production."))

    story.append(P("04&nbsp;&nbsp;Activation, seats and devices", h2))
    story.append(P(
        "Each Seat is activated with the Activation Code issued for it. A code is used "
        "once; the activated computer is recorded against the School's licence."))
    story.append(P(
        "Activation and periodic licence checks require a connection to our licence "
        "server. The Software tells the operator when a check is due and continues to "
        "work offline within the grace period shown in the app."))
    story.append(P(
        "If a licensed computer is replaced, lost or reinstalled, the School should release "
        "the old Seat from the admin panel or contact us. We will reissue the code for the "
        "new computer. We may refuse repeated transfers that suggest sharing outside the "
        "School."))
    story.append(P(
        "Activation Codes are confidential. The School must not publish them or share them "
        "with other schools."))

    story.append(P("05&nbsp;&nbsp;Fees, invoicing and taxes", h2))
    story.append(P(
        "The fees are the annual subscription stated above, invoiced per Seat. Fees are "
        "payable within 30 days of the invoice date, in Rwandan francs, by the method "
        "shown on the invoice. Fees exclude VAT and any other taxes, which are added where "
        "the law requires."))
    story.append(P(
        "Renewal fees may change with 60 days' notice before the end of a Term. Fees "
        "already paid are not refundable except as required by law or where we end this "
        "Agreement for our own convenience."))
    story.append(P(
        "If an invoice is 30 days overdue, we may suspend activation and licence checks "
        "after giving 10 days' written notice. The School's data remains on its computers "
        "and becomes fully available again once the account is settled."))

    story.append(P("06&nbsp;&nbsp;What we provide", h2))
    story.extend(B([
        "The Software and its Updates during the Term, at no extra cost.",
        "A licence server for activation and licence checks, operated with reasonable care.",
        "Support by phone, WhatsApp and email on business days, 08:00-17:00 (CAT), excluding public holidays in Rwanda.",
        "Remote assistance to install, activate and recover a licence; on-site visits only if separately agreed.",
        "Up to two remote training sessions for the School's administrators at the start of the Term.",
    ]))

    story.append(P("07&nbsp;&nbsp;School responsibilities", h2))
    story.extend(B([
        "Provide suitable computers (Windows 10 or 11, or Linux), a stable power supply, and internet access for activation and updates.",
        "Keep the Software and computers reasonably secure, and limit administrator access to trusted staff.",
        "Enter accurate data, and review reports before relying on them for decisions.",
        "Keep regular backups of School Data. The Software offers a backup feature, and backups remain the School's responsibility.",
        "Tell us promptly about lost or replaced computers, and about suspected misuse of codes or accounts.",
        "Use the Software in accordance with the laws of Rwanda.",
    ]))

    story.append(P("08&nbsp;&nbsp;School data and privacy", h2))
    story.append(P(
        "The School owns its School Data. We do not access, use or disclose it except as "
        "needed to provide support at the School's request, or where the law requires."))
    story.append(P(
        "The licence service receives only what is needed to run licensing: the licence and "
        "seat identifiers, a device fingerprint, an installation identifier, the app "
        "version and activity timestamps. It does not receive stock, pupil or staff records."))
    story.append(P(
        "We process personal data in accordance with Law No. 058/2021 of 13/10/2021 on the "
        "protection of personal data and privacy. Where the School's data includes personal "
        "data, the School is the controller and we act only on its instructions."))
    story.append(P(
        "On termination the School may export its data. We keep licence and activation "
        "records for 24 months for audit and reactivation, then delete them."))

    story.append(P("09&nbsp;&nbsp;Working offline", h2))
    story.append(P(
        "The Software is designed to work without an internet connection. Activation, "
        "renewal and periodic licence checks need one. If the School stays offline beyond "
        "the grace period, the Software may limit changes until a check succeeds. Data "
        "already recorded is kept."))

    story.append(P("10&nbsp;&nbsp;Warranty and liability", h2))
    story.append(P(
        "We warrant that the Software will perform materially as described in its "
        "documentation. If it does not, we will repair or replace it, or if that is not "
        "possible, refund the fees paid for the affected Term. This is the School's remedy "
        "for breach of this warranty."))
    story.append(P(
        "To the extent permitted by Rwandan law, we exclude implied warranties and are not "
        "liable for indirect or consequential loss, loss of profit, or loss of data the "
        "School failed to back up. Our total liability under this Agreement is limited to "
        "the fees the School paid in the 12 months before the event giving rise to the "
        "claim. Nothing here limits liability for fraud, wilful misconduct, or death or "
        "personal injury caused by negligence."))

    story.append(P("11&nbsp;&nbsp;Term, renewal and termination", h2))
    story.append(P(
        "This Agreement starts on the effective date and runs for the Term. It renews for "
        "successive 12-month periods unless either party gives 30 days' written notice "
        "before the end of the current period."))
    story.append(P(
        "Either party may end this Agreement if the other commits a material breach and "
        "does not cure it within 30 days of written notice, or becomes insolvent. The "
        "School may also end this Agreement for convenience at any time; fees already paid "
        "for the current period are not refunded, except where the law requires."))
    story.append(P(
        "On termination the licence stops and the School must stop using the Software. "
        "Clauses 08, 10, 12 and 13 survive termination."))

    story.append(P("12&nbsp;&nbsp;Intellectual property and confidentiality", h2))
    story.append(P(
        "The Software, its source code, design, name and logo remain our property. The "
        "School receives only the licence granted in clause 03 and may not copy, modify, "
        "reverse engineer or resell the Software except as the law allows."))
    story.append(P(
        "Each party keeps confidential the other's non-public information learned under "
        "this Agreement and uses it only for this Agreement. This does not cover "
        "information that is public, already known, or required to be disclosed by law."))
    story.append(P(
        "The School allows us to display its name and logo in a list of schools using "
        "Kontaa, unless it asks us in writing not to."))

    story.append(P("13&nbsp;&nbsp;Changes, law and notices", h2))
    story.append(P(
        "We may update these terms for a new Term by giving 60 days' notice before "
        "renewal. Updates to the Software within a Term will not materially reduce the "
        "features the School relies on."))
    story.append(P(
        "This Agreement is governed by the laws of Rwanda. The parties will try in good "
        "faith to settle any dispute within 30 days; if they cannot, the courts of Kigali "
        "have exclusive jurisdiction."))
    story.append(P(
        "Notices are valid if delivered by hand or email to the addresses on the invoice "
        "or in the details above. This Agreement, with its details and any invoice it "
        "refers to, is the entire agreement between the parties and replaces earlier "
        "discussions. It may be signed in counterparts, including by scanned or electronic "
        "signature."))

    story.append(Spacer(1, 9 * mm))
    story.append(Paragraph(
        "SIGNED by the parties on the dates written below.", kicker))
    story.append(Spacer(1, 2.5 * mm))
    story.append(KeepTogether([signature_block()]))
    return story


# ---------------------------------------------------------------------------
# Terms and conditions
# ---------------------------------------------------------------------------

def terms_story() -> list:
    story: list = []
    story.append(P(
        "These terms apply to every school that activates a Kontaa licence and to every "
        "member of staff who uses the Software under that licence. They are written to be "
        "read alongside the School's Software Licence and Service Agreement.", body))
    story.append(Spacer(1, 3 * mm))
    story.append(facts([
        ("EACH COMPUTER", "One six-digit activation code per paid seat."),
        ("PHONES", "Up to three phones per seat, at no extra cost."),
        ("OFFLINE FIRST", "Stock work continues without internet."),
        ("SUPPORT", "08:00-17:00 CAT, business days."),
    ]))
    story.append(Spacer(1, 6 * mm))

    story.append(callout(
        "In short",
        "One licence covers one school, for the seats it has paid for. Each computer uses "
        "its own activation code, and up to three phones can work with each seat. Kontaa "
        "works offline and needs the internet now and then to check the licence. Your stock "
        "data belongs to your school, so keep regular backups.", "tip"))
    story.append(Spacer(1, 2 * mm))

    story.append(P("01&nbsp;&nbsp;Who these terms apply to", h2))
    story.append(P(
        "These terms apply to the School that holds the licence and to everyone it allows "
        "to use the Software, including administrators, storekeepers and approvers. By "
        "activating the Software or using it, the School accepts these terms. Where the "
        "School has also signed a Software Licence and Service Agreement, that Agreement "
        "prevails if the two differ."))

    story.append(P("02&nbsp;&nbsp;Your licence", h2))
    story.append(P(
        "The licence is non-exclusive, non-transferable and limited to the number of "
        "computer seats stated in the Agreement or invoice. It is for the School's internal "
        "administration only. It does not allow use by another school, resale, sublicensing, "
        "or providing the Software to third parties as a service."))
    story.append(P(
        "Each paid seat may connect up to three phones, for staff of the School acting under "
        "its direction. Phones are used for scanning and stock tasks and do not use a seat."))

    story.append(P("03&nbsp;&nbsp;Activation codes", h2))
    story.append(P(
        "Each seat has its own six-digit activation code. A code is used once and is bound "
        "to the computer it activates. Keep codes confidential and never publish them or "
        "share them with another school."))
    story.append(P(
        "If a computer is replaced, lost or reinstalled, release the old seat from the admin "
        "panel or contact us so the code can be reissued. We may refuse repeated transfers "
        "that suggest sharing outside the School."))

    story.append(P("04&nbsp;&nbsp;The licence service", h2))
    story.append(P(
        "Activation and periodic licence checks go through our licence server, so they need "
        "an internet connection. The Software tells the operator when a check is due and "
        "keeps working offline within the grace period shown in the app."))
    story.append(P(
        "If the School stays offline beyond the grace period, the Software may limit "
        "changes until a check succeeds. Data already recorded is never discarded."))

    story.append(P("05&nbsp;&nbsp;Accounts, roles and security", h2))
    story.append(P(
        "The School's administrators create user accounts and assign roles such as "
        "storekeeper and approver. Each person uses their own account. Deactivate the "
        "account of anyone who leaves the School or changes role, and do not share "
        "passwords between staff. The School is responsible for activity performed under "
        "its accounts."))

    story.append(P("06&nbsp;&nbsp;School data and backups", h2))
    story.append(P(
        "The School owns its School Data. It is stored on the School's computers, and on "
        "any server sync the School chooses to configure. Keep regular backups using the "
        "Software's backup feature or your own tools. Backups are the School's "
        "responsibility, and we cannot recover data that was never backed up. Before the "
        "licence ends, export any data the School wishes to keep."))

    story.append(P("07&nbsp;&nbsp;Personal data", h2))
    story.append(P(
        "We process personal data in accordance with Law No. 058/2021 of 13/10/2021 on the "
        "protection of personal data and privacy. Where School Data includes personal data, "
        "the School is the controller and we act only on its instructions. For licensing we "
        "receive only the licence and seat identifiers, a device fingerprint, an "
        "installation identifier, the app version and activity timestamps. Stock, pupil and "
        "staff records do not leave the School's computers for licensing."))

    story.append(P("08&nbsp;&nbsp;Acceptable use", h2))
    story.append(P("The School and its staff must not:"))
    story.extend(B([
        "Copy, modify, reverse engineer or resell the Software, except as the law allows.",
        "Share activation codes, accounts or licence files with other schools.",
        "Use another school's licence or attempt to bypass licence checks.",
        "Interfere with the licence server or use the Software to break the law.",
    ]))

    story.append(P("09&nbsp;&nbsp;Updates", h2))
    story.append(P(
        "We release Updates during the Term at no extra cost. Keep the Software up to date so "
        "that support and licence checks work correctly. Updates may add, change or remove "
        "features, but we will not materially reduce the features the School relies on mid-Term."))

    story.append(P("10&nbsp;&nbsp;Support", h2))
    story.append(P(
        "Support is available by phone, WhatsApp and email on business days, 08:00-17:00 "
        "(CAT), excluding public holidays in Rwanda. We help remotely with installation, "
        "activation and licence recovery. On-site visits are available only if separately "
        "agreed."))

    story.append(P("11&nbsp;&nbsp;Fees and renewal", h2))
    story.append(P(
        "Fees, invoicing and payment terms are set out in the Agreement and on the invoice. "
        "Licences renew for successive 12-month periods unless either party gives 30 days' "
        "written notice before the end of the current period. If an invoice is 30 days "
        "overdue, we may suspend activation and licence checks after giving 10 days' written "
        "notice; the School's data stays on its computers throughout."))

    story.append(P("12&nbsp;&nbsp;Availability", h2))
    story.append(P(
        "We operate the licence server with reasonable care and may pause it briefly for "
        "maintenance. We do not guarantee uninterrupted availability of the licence server, "
        "but the Software keeps working offline within its grace period. Planned maintenance "
        "is announced where practicable."))

    story.append(P("13&nbsp;&nbsp;Intellectual property", h2))
    story.append(P(
        "The Software, its source code, design, name and logo remain our property. The School "
        "receives only the licence described above."))

    story.append(P("14&nbsp;&nbsp;Liability", h2))
    story.append(P(
        "Our liability is as set out in the Agreement. In summary, it is limited to the fees "
        "paid in the 12 months before the event giving rise to the claim, and we are not "
        "liable for indirect or consequential loss or for data the School failed to back up. "
        "Nothing in these terms limits liability that cannot be limited by law, including "
        "for fraud or wilful misconduct."))

    story.append(P("15&nbsp;&nbsp;Ending use", h2))
    story.append(P(
        "When a licence expires or is terminated, the School must stop using the Software "
        "and may export its data first. Clauses 06, 07, 13 and 14 continue to apply after "
        "use ends."))

    story.append(P("16&nbsp;&nbsp;Changes to these terms", h2))
    story.append(P(
        "We may update these terms for a new Term by giving 60 days' notice before renewal. "
        "Using the Software after the new Term begins means the School accepts the updated "
        "terms."))

    story.append(P("17&nbsp;&nbsp;Law and contact", h2))
    story.append(P(
        "These terms are governed by the laws of Rwanda, and the courts of Kigali have "
        "exclusive jurisdiction. Questions about these terms or the licence can be sent "
        "through the contact details on your invoice or at the address below."))
    story.append(Spacer(1, 4 * mm))
    story.append(callout(
        "Need help?",
        "Write to us through the support contacts on your invoice, or visit "
        f"{SITE}. Keep your Licence ID ready so we can help faster."))
    return story


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

def build(path: Path, story: list, title: str, subtitle: str, label: str, short_title: str):
    doc = BaseDocTemplate(
        str(path), pagesize=A4, title=title, author="Kontaa", subject=subtitle,
        creator="Kontaa",
    )
    first = PageTemplate(
        id="first",
        frames=[Frame(MARGIN_X, MARGIN_BOTTOM, CONTENT_W, FIRST_TOP - MARGIN_BOTTOM,
                      leftPadding=0, rightPadding=0, topPadding=0, bottomPadding=0)],
        onPage=lambda c, d: draw_first(c, d, title, subtitle, label),
    )
    later = PageTemplate(
        id="later",
        frames=[Frame(MARGIN_X, MARGIN_BOTTOM, CONTENT_W, LATER_TOP - MARGIN_BOTTOM,
                      leftPadding=0, rightPadding=0, topPadding=0, bottomPadding=0)],
        onPage=lambda c, d: draw_later(c, d, short_title),
    )
    doc.addPageTemplates([first, later])
    doc.build(story, canvasmaker=NumberedCanvas)
    print(f"Wrote {path.relative_to(ROOT)} ({path.stat().st_size // 1024} KB)")


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    build(
        OUT_DIR / "kontaa-school-agreement.pdf",
        [NextPageTemplate("later")] + agreement_story(),
        "Kontaa Software Licence and Service Agreement",
        "Between the School and Kontaa  ·  Version 1.0  ·  October 2026",
        "School agreement",
        "Software Licence and Service Agreement",
    )
    build(
        OUT_DIR / "kontaa-terms-and-conditions.pdf",
        [NextPageTemplate("later")] + terms_story(),
        "Kontaa Terms and Conditions of Use",
        "For schools and staff using the Kontaa stock management system  ·  October 2026",
        "Terms and conditions",
        "Terms and Conditions of Use",
    )


if __name__ == "__main__":
    main()
