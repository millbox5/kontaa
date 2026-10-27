#!/usr/bin/env python3
"""Build the branded Kontaa user manual PDF.

Run with a Python environment that has reportlab installed:
    /tmp/opencode/pdfvenv/bin/python tool/build_user_manual.py
"""

from __future__ import annotations

import os
from pathlib import Path

from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER, TA_LEFT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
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
from reportlab.platypus.tableofcontents import TableOfContents

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "assets" / "manual" / "kontaa-user-manual.pdf"
LOGO = ROOT / "branding" / "promo" / "kontaa-logo.png"
SHOTS = ROOT / "branding" / "promo" / "screenshots"

PRIMARY = colors.HexColor("#0D00FF")
PRIMARY_DARK = colors.HexColor("#0500A6")
GREEN = colors.HexColor("#72BA1D")
ACCENT = colors.HexColor("#F9A825")
DANGER = colors.HexColor("#C62828")
INK = colors.HexColor("#111111")
BODY = colors.HexColor("#333333")
MUTED = colors.HexColor("#626B7A")
PAPER = colors.HexColor("#F5F7FB")
BORDER = colors.HexColor("#DDE2EC")

PAGE_W, PAGE_H = A4
MARGIN_X = 18 * mm
MARGIN_TOP = 24 * mm
MARGIN_BOTTOM = 21 * mm
CONTENT_W = PAGE_W - 2 * MARGIN_X
CONTENT_H = PAGE_H - MARGIN_TOP - MARGIN_BOTTOM

pdfmetrics.registerFont(TTFont("Gilroy", str(ROOT / "fonts" / "truetype" / "Gilroy-Light.ttf")))
pdfmetrics.registerFont(TTFont("Gilroy-Bold", str(ROOT / "fonts" / "truetype" / "Gilroy-ExtraBold.ttf")))
pdfmetrics.registerFontFamily("Gilroy", normal="Gilroy", bold="Gilroy-Bold", italic="Gilroy", boldItalic="Gilroy-Bold")

ss = getSampleStyleSheet()

body = ParagraphStyle(
    "Body", parent=ss["BodyText"], fontName="Gilroy", fontSize=10.2, leading=15.2,
    textColor=BODY, spaceAfter=6, alignment=TA_LEFT,
)
body_tight = ParagraphStyle("BodyTight", parent=body, spaceAfter=3)
small = ParagraphStyle("Small", parent=body, fontSize=8.7, leading=12.2, textColor=MUTED)
h1 = ParagraphStyle(
    "H1", parent=body, fontName="Gilroy-Bold", fontSize=25, leading=29,
    textColor=INK, spaceBefore=1, spaceAfter=8,
)
kicker = ParagraphStyle(
    "Kicker", parent=body, fontName="Gilroy-Bold", fontSize=8.2, leading=10,
    textColor=GREEN, spaceAfter=4,
)
h2 = ParagraphStyle(
    "H2", parent=body, fontName="Gilroy-Bold", fontSize=13.2, leading=16,
    textColor=PRIMARY, spaceBefore=8, spaceAfter=5,
)
h3 = ParagraphStyle(
    "H3", parent=body, fontName="Gilroy-Bold", fontSize=10.8, leading=13,
    textColor=INK, spaceBefore=6, spaceAfter=3,
)
bullet = ParagraphStyle(
    "Bullet", parent=body, leftIndent=10, bulletIndent=0, spaceAfter=3.5,
    bulletFontName="Helvetica", bulletFontSize=8, bulletColor=GREEN,
)
caption = ParagraphStyle(
    "Caption", parent=body, fontSize=8.4, leading=11, textColor=MUTED,
    alignment=TA_CENTER, spaceBefore=3, spaceAfter=7,
)
toc_head = ParagraphStyle(
    "TocHead", parent=h1, fontSize=28, spaceAfter=14,
)
toc_entry = ParagraphStyle(
    "TocEntry", parent=body, fontName="Gilroy-Bold", fontSize=9.4, leading=14.2,
    textColor=INK, spaceBefore=0, spaceAfter=0,
)
step_num = ParagraphStyle(
    "StepNum", parent=body, fontName="Gilroy-Bold", fontSize=11, leading=14,
    textColor=PRIMARY, alignment=TA_LEFT,
)
callout_title = ParagraphStyle(
    "CalloutTitle", parent=body, fontName="Gilroy-Bold", fontSize=9.4, leading=12,
    textColor=INK, spaceAfter=2,
)
callout_body = ParagraphStyle(
    "CalloutBody", parent=body, fontSize=9.2, leading=13, textColor=BODY, spaceAfter=0,
)
table_head = ParagraphStyle(
    "TableHead", parent=body, fontName="Gilroy-Bold", fontSize=8.5, leading=10.5,
    textColor=colors.white,
)
table_body = ParagraphStyle(
    "TableBody", parent=body, fontSize=8.5, leading=11.5, textColor=BODY, spaceAfter=0,
)


def P(text: str, style=body) -> Paragraph:
    return Paragraph(text, style)


def H1(text: str, number: str | None = None, kicker_text: str | None = None) -> list:
    out = []
    if number or kicker_text:
        label = " / ".join(x for x in [number, kicker_text] if x)
        out.append(P(label.upper(), kicker))
    out.append(P(text, h1))
    return out


def H2(text: str) -> Paragraph:
    return P(text, h2)


def H3(text: str) -> Paragraph:
    return P(text, h3)


def B(items: list[str]) -> list:
    return [Paragraph(item, bullet, bulletText="•") for item in items]


def steps(items: list[str]) -> Table:
    rows = []
    for i, item in enumerate(items, 1):
        rows.append([P(f"{i}.", step_num), P(item, body_tight)])
    t = Table(rows, colWidths=[8 * mm, CONTENT_W - 8 * mm], hAlign="LEFT")
    t.setStyle(TableStyle([
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("LEFTPADDING", (0, 0), (-1, -1), 0),
        ("RIGHTPADDING", (0, 0), (-1, -1), 2),
        ("TOPPADDING", (0, 0), (-1, -1), 1),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 4),
    ]))
    return t


def callout(title: str, text: str, kind: str = "tip") -> Table:
    palette = {
        "tip": (colors.HexColor("#F2F8E9"), GREEN),
        "note": (colors.HexColor("#EEF0FF"), PRIMARY),
        "warning": (colors.HexColor("#FFF6E5"), ACCENT),
        "danger": (colors.HexColor("#FDEEEE"), DANGER),
    }
    bg, bar = palette.get(kind, palette["tip"])
    inner = [P(title, callout_title), P(text, callout_body)]
    t = Table([[inner]], colWidths=[CONTENT_W])
    t.setStyle(TableStyle([
        ("BACKGROUND", (0, 0), (-1, -1), bg),
        ("LINEBEFORE", (0, 0), (0, -1), 3, bar),
        ("LEFTPADDING", (0, 0), (-1, -1), 10),
        ("RIGHTPADDING", (0, 0), (-1, -1), 10),
        ("TOPPADDING", (0, 0), (-1, -1), 8),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 8),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
    ]))
    return t


def shot(filename: str, caption_text: str, width: float = 160 * mm) -> KeepTogether:
    path = SHOTS / filename
    img = Image(str(path), width=width, height=width * 1000 / 1600)
    img.hAlign = "CENTER"
    return KeepTogether([img, P(caption_text, caption)])


def data_table(rows: list[list[str]], widths: list[float]) -> Table:
    data = [[P(c, table_head) for c in rows[0]]]
    data += [[P(c, table_body) for c in row] for row in rows[1:]]
    t = Table(data, colWidths=widths, repeatRows=1, hAlign="LEFT")
    style = [
        ("BACKGROUND", (0, 0), (-1, 0), PRIMARY),
        ("TEXTCOLOR", (0, 0), (-1, 0), colors.white),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("GRID", (0, 0), (-1, -1), 0.35, BORDER),
        ("ROWBACKGROUNDS", (0, 1), (-1, -1), [colors.white, PAPER]),
        ("LEFTPADDING", (0, 0), (-1, -1), 6),
        ("RIGHTPADDING", (0, 0), (-1, -1), 6),
        ("TOPPADDING", (0, 0), (-1, -1), 5),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 5),
    ]
    t.setStyle(TableStyle(style))
    return t


def flow(labels: list[str]) -> Table:
    box_style = ParagraphStyle(
        "FlowBox", parent=body, fontName="Gilroy-Bold", fontSize=8.2, leading=10,
        textColor=colors.white, alignment=TA_CENTER, spaceAfter=0,
    )
    arrow_style = ParagraphStyle(
        "FlowArrow", parent=body, fontName="Helvetica-Bold", fontSize=13, leading=14,
        textColor=GREEN, alignment=TA_CENTER, spaceAfter=0,
    )
    n = len(labels)
    arrow_w = 7 * mm
    box_w = (CONTENT_W - (n - 1) * arrow_w) / n
    cells, widths = [], []
    for i, label in enumerate(labels):
        cells.append(P(label, box_style))
        widths.append(box_w)
        if i < n - 1:
            cells.append(P("→", arrow_style))
            widths.append(arrow_w)
    t = Table([cells], colWidths=widths, hAlign="LEFT")
    style = [
        ("BACKGROUND", (0, 0), (-1, -1), colors.white),
        ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
        ("ALIGN", (0, 0), (-1, -1), "CENTER"),
        ("LEFTPADDING", (0, 0), (-1, -1), 3),
        ("RIGHTPADDING", (0, 0), (-1, -1), 3),
        ("TOPPADDING", (0, 0), (-1, -1), 8),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 8),
    ]
    for i in range(n):
        col = 2 * i
        style.append(("BACKGROUND", (col, 0), (col, 0), PRIMARY))
        style.append(("TEXTCOLOR", (col, 0), (col, 0), colors.white))
    t.setStyle(TableStyle(style))
    return t


def rule(color=GREEN, thickness=1.2, space_before=4, space_after=8) -> list:
    return [Spacer(1, space_before), Table([[""]], colWidths=[CONTENT_W], rowHeights=[0.01],
            style=TableStyle([("LINEABOVE", (0, 0), (-1, -1), thickness, color)])), Spacer(1, space_after)]


# ---------------------------------------------------------------------------
# Page decoration
# ---------------------------------------------------------------------------

def draw_cover(canvas, doc):
    canvas.saveState()
    canvas.setFillColor(PRIMARY)
    canvas.rect(0, 0, PAGE_W, PAGE_H, stroke=0, fill=1)
    # Green geometry, echoing the app's top rail.
    canvas.setFillColor(GREEN)
    canvas.setFillAlpha(0.95)
    p = canvas.beginPath()
    p.moveTo(PAGE_W * 0.60, PAGE_H)
    p.lineTo(PAGE_W, PAGE_H)
    p.lineTo(PAGE_W, PAGE_H * 0.52)
    p.close()
    canvas.drawPath(p, stroke=0, fill=1)
    canvas.setFillAlpha(1)
    canvas.setStrokeColor(colors.Color(1, 1, 1, alpha=0.18))
    canvas.setLineWidth(0.8)
    for i in range(6):
        y = 58 * mm + i * 7 * mm
        canvas.line(0, y, PAGE_W, y - 22 * mm)

    # White badge keeps the blue logo legible on the blue cover.
    canvas.setFillColor(colors.white)
    canvas.roundRect(20 * mm, PAGE_H - 47 * mm, 26 * mm, 26 * mm, 5 * mm, stroke=0, fill=1)
    canvas.drawImage(str(LOGO), 22 * mm, PAGE_H - 45 * mm, 22 * mm, 22 * mm,
                     preserveAspectRatio=True, anchor="c", mask="auto")

    canvas.setFillColor(GREEN)
    canvas.setFont("Gilroy-Bold", 8.5)
    canvas.drawString(20 * mm, PAGE_H - 68 * mm, "U S E R   M A N U A L")
    canvas.setFillColor(colors.white)
    canvas.setFont("Gilroy-Bold", 58)
    canvas.drawString(19 * mm, PAGE_H - 96 * mm, "Kontaa")
    canvas.setFont("Gilroy", 18)
    canvas.drawString(20 * mm, PAGE_H - 111 * mm, "School stock, under control.")

    canvas.setFillColor(colors.Color(1, 1, 1, alpha=0.86))
    canvas.setFont("Gilroy", 10.5)
    canvas.drawString(20 * mm, PAGE_H - 126 * mm,
                      "A complete guide to inventory, movements, requisitions,")
    canvas.drawString(20 * mm, PAGE_H - 132 * mm,
                      "reports, staff access, licences and updates.")

    canvas.setStrokeColor(colors.Color(1, 1, 1, alpha=0.45))
    canvas.setLineWidth(0.7)
    canvas.line(20 * mm, 42 * mm, PAGE_W - 20 * mm, 42 * mm)
    canvas.setFillColor(colors.white)
    canvas.setFont("Gilroy-Bold", 9)
    canvas.drawString(20 * mm, 32 * mm, "VERSION 1.6.2")
    canvas.setFont("Gilroy", 9)
    canvas.drawRightString(PAGE_W - 20 * mm, 32 * mm, "kontaa.service.kaascan.com")
    canvas.restoreState()


def draw_body(canvas, doc):
    canvas.saveState()
    # Header
    canvas.drawImage(str(LOGO), MARGIN_X, PAGE_H - 19.5 * mm, 9 * mm, 9 * mm,
                     preserveAspectRatio=True, anchor="c", mask="auto")
    canvas.setFillColor(INK)
    canvas.setFont("Gilroy-Bold", 10.5)
    canvas.drawString(MARGIN_X + 12 * mm, PAGE_H - 14.2 * mm, "Kontaa")
    canvas.setFillColor(MUTED)
    canvas.setFont("Gilroy", 7.6)
    canvas.drawString(MARGIN_X + 12 * mm, PAGE_H - 18.2 * mm, "User manual")
    canvas.drawRightString(PAGE_W - MARGIN_X, PAGE_H - 14.2 * mm, "Version 1.6.2")
    canvas.setStrokeColor(GREEN)
    canvas.setLineWidth(1.1)
    canvas.line(MARGIN_X, PAGE_H - 22 * mm, PAGE_W - MARGIN_X, PAGE_H - 22 * mm)

    # Footer
    canvas.setStrokeColor(BORDER)
    canvas.setLineWidth(0.5)
    canvas.line(MARGIN_X, 15 * mm, PAGE_W - MARGIN_X, 15 * mm)
    canvas.setFillColor(MUTED)
    canvas.setFont("Gilroy", 7.5)
    canvas.drawString(MARGIN_X, 10 * mm, "Kontaa  ·  School stock, under control.")
    canvas.setFillColor(PRIMARY)
    canvas.setFont("Gilroy-Bold", 8)
    canvas.drawRightString(PAGE_W - MARGIN_X, 10 * mm, str(canvas.getPageNumber()))
    canvas.restoreState()


def draw_back(canvas, doc):
    canvas.saveState()
    canvas.setFillColor(PRIMARY)
    canvas.rect(0, 0, PAGE_W, PAGE_H, stroke=0, fill=1)
    canvas.setFillColor(GREEN)
    p = canvas.beginPath()
    p.moveTo(PAGE_W * 0.55, PAGE_H)
    p.lineTo(PAGE_W, PAGE_H)
    p.lineTo(PAGE_W, PAGE_H * 0.66)
    p.close()
    canvas.drawPath(p, stroke=0, fill=1)
    canvas.setStrokeColor(colors.Color(1, 1, 1, alpha=0.16))
    canvas.setLineWidth(0.8)
    for i in range(7):
        y = 45 * mm + i * 8 * mm
        canvas.line(0, y, PAGE_W, y - 18 * mm)

    canvas.setFillColor(colors.white)
    canvas.roundRect(20 * mm, PAGE_H - 43 * mm, 24 * mm, 24 * mm, 4 * mm, stroke=0, fill=1)
    canvas.drawImage(str(LOGO), 22 * mm, PAGE_H - 41 * mm, 20 * mm, 20 * mm,
                     preserveAspectRatio=True, anchor="c", mask="auto")

    canvas.setFillColor(GREEN)
    canvas.setFont("Gilroy-Bold", 8.5)
    canvas.drawString(20 * mm, PAGE_H - 58 * mm, "S U P P O R T")
    canvas.setFillColor(colors.white)
    canvas.setFont("Gilroy-Bold", 31)
    canvas.drawString(19 * mm, PAGE_H - 78 * mm, "We are here to help.")
    canvas.setFont("Gilroy", 12)
    canvas.setFillColor(colors.Color(1, 1, 1, alpha=0.90))
    text = canvas.beginText(20 * mm, PAGE_H - 96 * mm)
    text.setFont("Gilroy", 10.5)
    text.setLeading(15)
    for line in [
        "If this manual does not answer your question, contact the Kontaa support",
        "team with the school name, the device you are using, the app version and",
        "a description of what happened. Screenshots and the exact error message",
        "help us resolve issues faster.",
    ]:
        text.textLine(line)
    canvas.drawText(text)

    canvas.setStrokeColor(colors.Color(1, 1, 1, alpha=0.45))
    canvas.setLineWidth(0.8)
    canvas.line(20 * mm, 105 * mm, PAGE_W - 20 * mm, 105 * mm)
    canvas.setFillColor(GREEN)
    canvas.setFont("Gilroy-Bold", 14)
    canvas.drawString(20 * mm, 93 * mm, "kontaa.service.kaascan.com")
    canvas.setFillColor(colors.Color(1, 1, 1, alpha=0.75))
    canvas.setFont("Gilroy", 8.5)
    canvas.drawString(20 * mm, 85 * mm, "Version 1.6.2  ·  Rwandan Schools Stock Management System")

    canvas.setFillColor(colors.white)
    canvas.roundRect(20 * mm, 30 * mm, 20 * mm, 20 * mm, 3 * mm, stroke=0, fill=1)
    canvas.drawImage(str(LOGO), 22 * mm, 32 * mm, 16 * mm, 16 * mm,
                     preserveAspectRatio=True, anchor="c", mask="auto")
    canvas.setFillColor(colors.white)
    canvas.setFont("Gilroy-Bold", 18)
    canvas.drawString(45 * mm, 41 * mm, "Kontaa")
    canvas.setFont("Gilroy", 9)
    canvas.setFillColor(colors.Color(1, 1, 1, alpha=0.78))
    canvas.drawString(45 * mm, 35 * mm, "School stock, under control.")
    canvas.restoreState()


class ManualDoc(BaseDocTemplate):
    def __init__(self, filename, **kwargs):
        super().__init__(filename, **kwargs)
        cover_frame = Frame(0, 0, PAGE_W, PAGE_H, id="cover_frame",
                            leftPadding=0, rightPadding=0, topPadding=0, bottomPadding=0)
        body_frame = Frame(MARGIN_X, MARGIN_BOTTOM, CONTENT_W, CONTENT_H, id="body_frame",
                           leftPadding=0, rightPadding=0, topPadding=0, bottomPadding=0)
        self.addPageTemplates([
            PageTemplate(id="Cover", frames=[cover_frame], onPage=draw_cover),
            PageTemplate(id="Body", frames=[body_frame], onPage=draw_body),
            PageTemplate(id="Back", frames=[cover_frame], onPage=draw_back),
        ])

    def afterFlowable(self, flowable):
        if isinstance(flowable, Paragraph) and flowable.style.name == "H1":
            text = flowable.getPlainText()
            level = 0
            self.notify("TOCEntry", (level, text, self.page))


# ---------------------------------------------------------------------------
# Story
# ---------------------------------------------------------------------------

story = []
story.append(Spacer(1, 1))
story.append(NextPageTemplate("Body"))
story.append(PageBreak())

# Welcome
story += H1("Welcome to Kontaa", "A", "Introducing the manual")
story.append(P(
    "Kontaa is the stock management system for Rwandan schools. It keeps the store "
    "register, tracks every movement, routes requisitions to the right approvers and "
    "turns daily records into reports you can act on."
))
story.append(P(
    "This manual is written for the people who use Kontaa every day: the school "
    "administrator who sets it up, the storekeeper who receives and issues stock, "
    "department heads who request items, and auditors who need a clear trail."
))
story.append(H2("How this manual is organised"))
story.append(P(
    "The guide follows the way work moves through the school. Start with setup and "
    "sign-in, then learn the register, record movements, run requisitions, and finish "
    "with reporting, staff access, licensing and maintenance. Each chapter is short "
    "enough to use at the desk while you work."
))
story.append(P(
    "Screenshots come from the desktop app. The mobile layout stacks the same actions "
    "into menus and cards, but the names and workflow are the same."
))
story.append(callout(
    "Already know what you need?",
    "The Quick reference at the back lists the everyday task paths. The Contents page "
    "links every chapter by page number.",
    "note",
))
story.append(Spacer(1, 5 * mm))
story.append(H2("A note on data and permissions"))
story.append(P(
    "Kontaa works offline and syncs when a connection is available. What you can see "
    "and change depends on your role. If a button described here is missing, your "
    "account probably does not have that permission; ask your System Administrator."
))
story.append(PageBreak())

# Contents
story.append(P("CONTENTS", kicker))
story.append(P("What is inside", toc_head))
toc = TableOfContents()
toc.levelStyles = [toc_entry]
toc.dotsMinLevel = 0
story.append(toc)
story.append(Spacer(1, 8 * mm))
story.append(callout(
    "Tip",
    "Use the PDF bookmarks or your viewer's search to jump straight to a task. "
    "Page numbers in this manual match the footer.",
    "tip",
))
story.append(PageBreak())

# 1 Getting started
story += H1("Getting started", "01", "Setup and first launch")
story.append(P(
    "Kontaa runs as a desktop app on Windows, Linux and macOS, and as a mobile app on "
    "Android. The first launch asks you to create the school account or sign in to one "
    "that already exists. Take a few minutes to prepare the details before you begin."
))
story.append(H2("What you need"))
story += B([
    "The school's official name and a contact email for the administrator.",
    "A desktop or phone with a stable connection for the first setup and activation.",
    "Your school's licence key, if the school already has one.",
    "A list of departments and the people who will approve requisitions.",
])
story.append(H2("Set up the school"))
story.append(steps([
    "Install and open Kontaa. The welcome screen offers <b>Create a school account</b> and <b>Sign in</b>.",
    "Choose <b>Create a school account</b>, then enter the school name, your full name, email address and a password of at least eight characters.",
    "Select <b>Create account</b>. Kontaa creates the first account as the System Administrator.",
    "When the dashboard opens, open <b>Settings</b> and confirm the school details, currency, time zone and term dates.",
]))
story.append(shot("01-setup.png", "The welcome screen: create the school account or sign in to an existing one.", 164 * mm))
story.append(PageBreak())
story.append(H2("Your first-week checklist"))
story += B([
    "Create the departments and approvers you need for this term.",
    "Add categories and confirm the units your school uses.",
    "Add items manually or import the existing register with opening stock.",
    "Record one test receipt and one test issue, then check the movement ledger.",
    "Create staff accounts with the smallest role that fits each person.",
    "Open Licence and confirm the plan, seats and renewal date.",
])
story.append(callout(
    "Before you add stock",
    "Set up your departments, categories and units first. They keep the register "
    "consistent and make reports easier to compare across terms.",
    "tip",
))
story.append(H2("Who should do what"))
story.append(data_table([
    ["Task", "Usually done by"],
    ["Create the school account and complete Settings", "System Administrator"],
    ["Add departments and choose approvers", "School Administrator"],
    ["Build the item register and opening stock", "Storekeeper"],
    ["Create staff accounts and assign roles", "System Administrator"],
    ["Confirm the licence, seats and update status", "System Administrator"],
], [112 * mm, CONTENT_W - 112 * mm]))
story.append(H2("Common setup mistakes"))
story += B([
    "Making every staff member an administrator. Roles are there to protect the audit trail.",
    "Importing the opening stock file twice. The second import adds a second receipt.",
    "Leaving a department without an approver, so its requests cannot move.",
    "Setting term dates that do not match the school calendar, which skews term reports.",
])
story.append(PageBreak())

# 2 Sign in
story += H1("Sign in and accounts", "02", "Cloud and local access")
story.append(P(
    "A school account can be used in two ways. The cloud account signs in through "
    "PocketBase and works on any device. A local account signs in with a username and "
    "password on that computer, which is useful when the internet is unreliable."
))
story.append(H2("Sign in"))
story.append(steps([
    "Open Kontaa. If the school is already set up, choose <b>Sign in</b>.",
    "Enter the email address and password for a cloud account, or the username and password for a local account.",
    "Select <b>Sign in</b>. The dashboard opens with the data already synced for that school.",
]))
story.append(H2("Forgot your password?"))
story.append(P(
    "Use <b>Forgot password?</b> on the sign-in screen. Enter the email address on the "
    "account and follow the reset instructions. If the email does not arrive, ask your "
    "System Administrator to check the account or reset it from Users."
))
story.append(H2("Add a staff account"))
story.append(P(
    "Only administrators can create accounts. Each person should have their own account "
    "so the audit trail shows who did what."
))
story.append(steps([
    "Open <b>Users</b> from the sidebar.",
    "Select <b>New staff account</b>.",
    "Enter the full name, username, email address and a password of at least eight characters.",
    "Choose a role, then select <b>Create</b>. The account is created in PocketBase and can be used on any device.",
]))
story.append(callout(
    "Keep accounts personal",
    "Do not share the administrator password. Shared accounts destroy the audit trail "
    "and make it impossible to tell who approved or issued an item.",
    "warning",
))
story.append(PageBreak())

# 3 Dashboard
story += H1("The dashboard", "03", "Your daily starting point")
story.append(P(
    "The dashboard gives you a quick picture of the store and the work waiting for you. "
    "Use it at the start and end of each day to spot low stock, overdue requisitions and "
    "sync problems before they become urgent."
))
story.append(shot("02-dashboard.png", "The dashboard: stock value, item counts and the actions that need attention.", 164 * mm))
story.append(H2("What the cards mean"))
story += B([
    "<b>Inventory value</b> is the current quantity on hand multiplied by each item's unit cost.",
    "<b>Items tracked</b> counts active items in the register; archived items are excluded.",
    "<b>Low stock</b> shows items at or below their reorder level. Open the list to see what to order.",
    "<b>Open requisitions</b> counts requests that are still waiting for approval or issue.",
    "<b>Recent activity</b> shows the latest movements and requests so you can confirm that work is being recorded.",
])
story.append(H2("Shortcuts"))
story.append(P(
    "The main actions are repeated on the dashboard: <b>New item</b>, <b>Record movement</b>, "
    "<b>New requisition</b> and <b>Reports</b>. Use them when you are in a hurry; they open "
    "the same forms as the sidebar."
))
story.append(PageBreak())

# 4 School settings
story += H1("School settings", "04", "Make Kontaa fit your school")
story.append(P(
    "Settings holds the details that appear on screens, printed forms and reports. "
    "Complete it once at the start of the year, then review it when the school calendar "
    "or contact details change."
))
story.append(shot("10-settings.png", "Settings: school identity, term dates, categories and licence access.", 164 * mm))
story.append(H2("School identity"))
story.append(P(
    "Enter the school name, address, phone number and email exactly as they should appear "
    "on requisition forms. Add the school logo if you have one; it appears on printed "
    "documents and in the app header."
))
story.append(H2("Term dates and currency"))
story.append(P(
    "Set the current term's start and end dates. Reports use these dates for the "
    "<b>This term</b> period. Choose the currency that the school uses for stock values; "
    "the default is Rwandan francs (RWF)."
))
story.append(H2("Categories and departments"))
story.append(P(
    "Categories group similar items, such as stationery, cleaning or laboratory supplies. "
    "Departments identify who uses the stock and who approves requests. Both lists can be "
    "edited later without changing existing records."
))
story.append(callout(
    "A clean start matters",
    "Renaming a category does not break history, but deleting one can leave items "
    "uncategorised. Prefer archiving or renaming over deleting.",
    "warning",
))
story.append(PageBreak())

# 5 Inventory basics
story += H1("Inventory basics", "05", "The stock register")
story.append(P(
    "Inventory is the heart of Kontaa. Every item has a code, a unit, a category and a "
    "running balance. Movements change the balance; you should not edit a quantity "
    "directly unless you are correcting a count."
))
story.append(shot("03-inventory.png", "The inventory register with search, filters and the low-stock view.", 164 * mm))
story.append(H2("Finding an item"))
story += B([
    "Type part of the name, code or barcode in the search field.",
    "Use the category and department filters to narrow the list.",
    "Select <b>Low &amp; out</b> to see only items that need attention.",
    "Open a row to see its balance, cost, location and movement history.",
])
story.append(H2("Reading a row"))
story.append(P(
    "The row shows the item name and code, category, current quantity, unit and value. "
    "A green quantity is healthy, amber is at or below the reorder level, and red means "
    "the item is out of stock or negative after a correction."
))
story.append(H2("Item status"))
story.append(P(
    "Active items appear in the register and can be requested. Archived items are hidden "
    "from day-to-day work but remain in history and reports. Archive an item when it is no "
    "longer used; do not delete it if it has movements."
))
story.append(PageBreak())

# 6 Add and edit
story += H1("Add and edit items", "06", "Build the register")
story.append(P(
    "You can add items one at a time or import a spreadsheet. Add the essential details "
    "first; cost and reorder levels can be refined later."
))
story.append(H2("Add one item"))
story.append(steps([
    "Open <b>Inventory</b> and select <b>Add item</b>.",
    "Enter the item name, category, unit of measure, reorder level and reorder quantity.",
    "Optionally add a department, preferred supplier, unit cost, barcode and description.",
    "Select <b>Save</b>. The item appears in the register with an opening balance of zero unless you record a receipt.",
]))
story.append(H2("Edit details"))
story.append(P(
    "Open the item and choose <b>Edit details</b>. You can change the name, category, "
    "supplier, reorder settings, cost and description. Quantity is not edited here; use "
    "<b>Update stock</b> so the change is recorded as a movement."
))
story.append(H2("Update stock (physical count)"))
story.append(steps([
    "Open the item and choose <b>Update stock</b>.",
    "Enter the counted quantity on hand.",
    "Enter a reason, such as <b>Term stock count</b> or <b>Damaged items written off</b>.",
    "Select <b>Save stock</b>. Kontaa records an adjustment for the difference.",
]))
story.append(callout(
    "Count, do not guess",
    "Update stock is for a real physical count or a correction. For normal purchases use "
    "<b>Record movement → Receipt</b> so the supplier and cost are captured.",
    "tip",
))
story.append(PageBreak())

# 7 Import
story += H1("Import items", "07", "Bring in an existing list")
story.append(P(
    "If the school already keeps items in Excel or CSV, import them instead of typing "
    "each one. The importer lets you match columns, preview problems and create missing "
    "categories before anything is saved."
))
story.append(H2("Prepare the file"))
story.append(P(
    "Use the first row for column headings. The importer recognises common names, but you "
    "can map any column manually. Supported fields are:"
))
story.append(data_table([
    ["Field", "What it should contain"],
    ["Item name", "The name shown in the register (required)."],
    ["Item code", "A unique code or SKU; generated if omitted."],
    ["Category", "Existing category name, or a new one if allowed."],
    ["Unit", "Piece, box, ream, litre, kilogram and similar units."],
    ["Barcode", "Optional barcode or EAN."],
    ["Preferred supplier", "Matched by supplier name or code."],
    ["Reorder level / quantity", "When to reorder and how much to suggest."],
    ["Unit cost", "Last known cost per unit."],
    ["Opening quantity", "Starting balance, imported as an opening receipt."],
], [42 * mm, CONTENT_W - 42 * mm]))
story.append(Spacer(1, 5 * mm))
story.append(H2("Run the import"))
story.append(steps([
    "Open <b>Inventory → Import items</b>.",
    "Choose a CSV or Excel file. The first worksheet is read by default.",
    "Check the column mapping. Blue fields are matched; correct anything the importer guessed wrongly.",
    "Choose a default category and unit for rows that do not specify one.",
    "Review the preview. Rows with errors are listed before import; fix the file or skip them.",
    "Select <b>Import</b>. A summary shows how many items were created, updated or skipped.",
]))
story.append(callout(
    "Opening stock is a one-time action",
    "Import opening quantities only when you first set up the register. Importing the "
    "same file twice can double the stock. If you need to correct a balance, use "
    "<b>Update stock</b>.",
    "warning",
))
story.append(H2("Mapping tips"))
story += B([
    "Map the item name first; everything else can be corrected later.",
    "Leave a column unmapped rather than guessing. Extra columns in the file are ignored.",
    "If the sheet has a title row, delete it so the headings are on row one.",
    "Keep one item per row. Merged cells and totals rows are skipped or reported as errors.",
])
story.append(PageBreak())

# 8 Suppliers
story += H1("Suppliers", "08", "Who you buy from")
story.append(P(
    "Suppliers are the businesses that provide stock. Linking an item to a preferred "
    "supplier makes purchasing and reporting clearer, and gives you a contact when an "
    "order is late."
))
story.append(shot("07-suppliers.png", "The supplier list with contact details and item counts.", 164 * mm))
story.append(H2("Add a supplier"))
story.append(steps([
    "Open <b>Suppliers</b> and select <b>Add a supplier</b>.",
    "Enter the supplier name. Contact person, phone and TIN are optional but recommended.",
    "Select <b>Add supplier</b>. Kontaa assigns a supplier code automatically.",
]))
story.append(H2("Use a supplier"))
story.append(P(
    "When adding or editing an item, choose the supplier in <b>Preferred supplier</b>. "
    "On a receipt, the supplier field records who delivered the stock. The supplier list "
    "shows how many items each supplier provides."
))
story.append(callout(
    "Keep contact details current",
    "A phone number is often the fastest way to chase a delivery. Update it when the "
    "supplier changes account manager.",
    "tip",
))
story.append(PageBreak())

# 9 Stock movements
story += H1("Stock movements", "09", "The audit trail")
story.append(P(
    "Every change to a balance is a movement. Movements give the school a complete, "
    "dated history of what came in, what went out and why. Do not edit quantities "
    "silently; record the reason."
))
story.append(shot("04-stock-movements.png", "The movement ledger with type, quantity, reference and user.", 164 * mm))
story.append(H2("Movement types"))
story.append(data_table([
    ["Type", "Use it when…", "Effect"],
    ["Receipt", "Stock arrives from a supplier or another store.", "Increases balance"],
    ["Issue", "Stock leaves the store for a department or person.", "Decreases balance"],
    ["Transfer", "Stock moves between stores or locations.", "Moves balance"],
    ["Adjustment", "A count or correction changes the balance.", "Sets or corrects balance"],
    ["Disposal", "Stock is damaged, expired or written off.", "Decreases balance"],
    ["Return in", "Issued stock comes back to the store.", "Increases balance"],
], [28 * mm, 104 * mm, CONTENT_W - 132 * mm]))
story.append(Spacer(1, 4 * mm))
story.append(H2("Read the ledger"))
story.append(P(
    "The ledger is in date order, newest first. Each row shows the item, type, quantity, "
    "reference, store and the person who recorded it. Open a row for the full note and "
    "the balance before and after the movement."
))
story.append(PageBreak())

# 10 Record movement
story += H1("Record a movement", "10", "Receipts, issues and returns")
story.append(P(
    "Record movements as they happen. A same-day record is easier to justify than a "
    "reconstruction at the end of term."
))
story.append(H2("Receive stock"))
story.append(steps([
    "Open <b>Movements</b> and select <b>Record movement</b>.",
    "Choose <b>Receipt</b>, then select the item and the store.",
    "Enter the quantity received, the supplier and the unit cost if it changed.",
    "Add a reference such as the delivery note or invoice number.",
    "Select <b>Save movement</b>. The balance increases immediately and syncs in the background.",
]))
story.append(H2("Issue stock"))
story.append(steps([
    "Choose <b>Issue</b>, then select the item, store and department.",
    "Enter the quantity and the person receiving it.",
    "Add a note explaining the purpose, then save.",
]))
story.append(H2("Return or dispose"))
story.append(P(
    "Use <b>Return in</b> when unused stock comes back. Use <b>Disposal</b> for damaged, "
    "expired or unusable items. Both require a reason; the reason is part of the audit "
    "trail and appears in reports."
))
story.append(H2("Complete the form"))
story.append(data_table([
    ["Field", "Why it matters"],
    ["Item and store", "The balance changes in the store you choose, not always the main store."],
    ["Quantity", "Use the unit shown on the item. Do not convert unless the unit is changed first."],
    ["Supplier", "On a receipt, links the stock to who delivered it."],
    ["Unit cost", "Updates the value used by inventory reports."],
    ["Reference", "The delivery note, invoice or requisition number that proves the movement."],
    ["Note", "A short reason. This is the first thing an auditor reads."],
], [38 * mm, CONTENT_W - 38 * mm]))
story.append(Spacer(1, 3 * mm))
story.append(callout(
    "Never let stock go negative",
    "Kontaa warns when an issue or disposal is larger than the available balance. Check "
    "the physical shelf and recent movements before overriding a warning.",
    "danger",
))
story.append(PageBreak())

# 11 Requisitions
story += H1("Requisitions", "11", "From request to issue")
story.append(P(
    "A requisition is a request for stock from a department. It moves through review, "
    "approval and issue. Kontaa keeps the whole conversation and the final quantity in "
    "one place."
))
story.append(shot("05-requisitions.png", "Requisitions: waiting on me, ready to issue, my requests and all requests.", 164 * mm))
story.append(H2("The four tabs"))
story.append(data_table([
    ["Tab", "What it shows"],
    ["Waiting on me", "Requests where you are the next approver."],
    ["Ready to issue", "Approved requests that the storekeeper can fulfil."],
    ["My requests", "Requests you created, at any stage."],
    ["All requests", "Every request visible to your role."],
], [38 * mm, CONTENT_W - 38 * mm]))
story.append(Spacer(1, 4 * mm))
story.append(H2("Statuses"))
story.append(P(
    "A request starts as <b>Pending</b>. It becomes <b>Approved</b> when all required "
    "approvers agree, <b>Rejected</b> when an approver declines, and <b>Issued</b> when "
    "the stock has been handed over. Cancelled requests stay in history."
))
story.append(PageBreak())

# 12 Raise request
story += H1("Raise a request", "12", "Ask for what the department needs")
story.append(P(
    "Anyone with permission can raise a requisition. Be specific: the storekeeper needs "
    "to know the item, quantity and purpose to issue the right stock."
))
story.append(steps([
    "Open <b>Requisitions</b> and select <b>New requisition</b>.",
    "Choose the department that needs the stock.",
    "Add each item and the quantity requested. Use the search field to find items quickly.",
    "Add a note explaining the purpose, such as a class project or a term opening.",
    "Select <b>Submit request</b>. The request goes to the first approver.",
]))
story.append(H2("What happens next"))
story.append(P(
    "The approver sees the request under <b>Waiting on me</b>. They can approve it, reject "
    "it, or approve it for all remaining approvers. Once fully approved, it appears under "
    "<b>Ready to issue</b> for the storekeeper."
))
story.append(H2("What makes a good request"))
story += B([
    "Ask for the real quantity. A request for one ream when the class needs five slows everyone down.",
    "Use the note to say what the stock is for, not who should approve it.",
    "Keep one request per purpose. A mixed request is harder to approve and to audit.",
    "Check the item and unit before submitting; requesting a box when you need pieces changes the stock balance.",
])
story.append(H2("Request lifecycle"))
story.append(flow(["Submitted", "Approver review", "Ready to issue", "Issued"]))
story.append(Spacer(1, 4 * mm))
story.append(H2("Urgent requests"))
story += B([
    "Say why it is urgent in the note; the approver still has to make an informed decision.",
    "Contact the approver after submitting, but do not create a second request.",
    "Only an administrator can bypass a remaining approval step, and the shortcut is recorded.",
])
story.append(callout(
    "Check the department",
    "The department determines the approval route. A request sent to the wrong department "
    "can wait with the wrong person, so confirm it before submitting.",
    "warning",
))
story.append(PageBreak())

# 13 Approve
story += H1("Approve or reject", "13", "Make a clear decision")
story.append(P(
    "Approvers should review the item, quantity and purpose before deciding. The history "
    "records who approved or rejected the request and when."
))
story.append(shot("12-requisition-approvals.png", "An approver's view of a request with approve, reject and approve-for-everyone actions.", 164 * mm))
story.append(H2("Approve a request"))
story.append(steps([
    "Open <b>Requisitions → Waiting on me</b>.",
    "Select the request to open its details.",
    "Check the items, quantities and note. Add a comment if something needs clarification.",
    "Select <b>Approve</b>. If you are the only approver, the request becomes ready to issue.",
]))
story.append(H2("Reject a request"))
story.append(P(
    "Select <b>Reject</b> and give a reason. The requester sees the reason and can adjust "
    "the request. A rejection does not delete the request or its history."
))
story.append(H2("Approve for everyone"))
story.append(P(
    "The System Administrator and School Administrator can use <b>Approve for everyone</b> "
    "to clear the remaining approval steps in one action. Use it for urgent requests or "
    "when an approver is unavailable, and note why in the comment."
))
story.append(PageBreak())

# 14 Issue and print
story += H1("Issue and print", "14", "Complete the request")
story.append(P(
    "When a request is approved, the storekeeper issues the stock. Kontaa reduces the "
    "balance, records the movement and keeps the request linked to the issue."
))
story.append(H2("Issue stock"))
story.append(steps([
    "Open <b>Requisitions → Ready to issue</b>.",
    "Select the request and check that the approved quantities match what is on the shelf.",
    "Adjust the issued quantity only if the store cannot supply the full amount, and add a note.",
    "Select <b>Issue</b>. The request becomes <b>Issued</b> and the stock balance falls.",
]))
story.append(H2("Print a requisition form"))
story.append(P(
    "Open the request and select <b>Print form</b>. The PDF includes the school details, "
    "request number, department, items and approval signatures. Print it for the file or "
    "for the person collecting the stock."
))
story.append(H2("Cancel a request"))
story.append(P(
    "The requester can cancel a pending request before it is issued. Open it and select "
    "<b>Cancel request</b>, then give a reason. Cancelled requests remain visible in "
    "<b>All requests</b> for the audit trail."
))
story.append(callout(
    "Issue is not a reservation",
    "Stock is only reduced when you press <b>Issue</b>. Approving a request does not "
    "reserve the items, so another request can still use the same balance.",
    "note",
))
story.append(PageBreak())

# 15 Reports
story += H1("Reports", "15", "Turn records into decisions")
story.append(P(
    "Reports summarise the register and the movement history for a chosen period. Use "
    "them for term opening, end-of-term checks and conversations with the head teacher "
    "or finance office."
))
story.append(shot("06-reports.png", "The reports screen with report type, period and export options.", 164 * mm))
story.append(H2("Available reports"))
story.append(data_table([
    ["Report", "Use it to…"],
    ["Inventory value", "See the value of stock on hand by category and item."],
    ["Stock summary", "Review quantities, reorder levels and stock health."],
    ["Movements", "Audit receipts, issues, transfers, adjustments and disposals."],
    ["Requisitions", "See request volume, status and approval history."],
    ["Low stock", "Build a shopping list for items at or below reorder level."],
], [42 * mm, CONTENT_W - 42 * mm]))
story.append(Spacer(1, 4 * mm))
story.append(H2("Choose a period"))
story.append(P(
    "Select <b>All time</b>, <b>This term</b>, <b>This year</b>, <b>Last 30 days</b> or "
    "<b>Custom</b>. Term reports use the term dates in Settings, so keep those dates "
    "current."
))
story.append(callout(
    "Reports follow permissions",
    "Auditors and viewers can read reports without changing records. Department heads "
    "generally see their own department; administrators see the whole school.",
    "note",
))
story.append(PageBreak())

# 16 Export
story += H1("Export and need lists", "16", "Share the numbers")
story.append(P(
    "Every report can be exported as a CSV file for Excel or as a formatted PDF for "
    "printing and filing. Exports use the filters and period currently on screen."
))
story.append(steps([
    "Open <b>Reports</b> and choose the report and period.",
    "Apply any category, department or store filters.",
    "Select <b>Export CSV</b> for analysis, or <b>Export PDF</b> for a signed copy.",
    "Choose where to save the file. Kontaa suggests a folder and file name based on the report and date.",
]))
story.append(H2("Using the low-stock report"))
story.append(P(
    "The low-stock report lists each item at or below its reorder level, with the "
    "suggested reorder quantity. Export it before contacting suppliers, then record "
    "receipts as the stock arrives so the list stays accurate."
))
story.append(H2("Files and downloads"))
story.append(P(
    "Exported reports are saved to the folder you choose. On mobile, use the share sheet "
    "to send the file to email or a messaging app. Kontaa does not upload exports to the "
    "cloud unless you share them."
))
story.append(callout(
    "Check before you share",
    "Exports can contain costs, supplier names and staff names. Share them only with "
    "people who need the information.",
    "warning",
))
story.append(PageBreak())

# 17 Users and roles
story += H1("Users and roles", "17", "Give people the right access")
story.append(P(
    "Kontaa uses role-based access. A role decides which screens a person can open and "
    "which actions they can take. Assign the smallest role that lets someone do their job."
))
story.append(shot("08-users.png", "The users screen: staff accounts, roles and account status.", 164 * mm))
story.append(H2("The roles"))
story.append(data_table([
    ["Role", "Best for", "Typical access"],
    ["System Administrator", "The person who owns Kontaa", "Everything, including settings and licences"],
    ["School Administrator", "Head teacher or deputy", "Most school operations and approvals"],
    ["Storekeeper", "The person running the store", "Inventory, movements, issues and reports"],
    ["Department Head", "Heads of department", "Raise requests and approve their department"],
    ["Auditor", "Internal or external audit", "Read-only access to records and reports"],
    ["Viewer", "Anyone who only needs to see stock", "Read-only access to selected screens"],
    ["Normal Staff", "Teachers and other staff", "Raise and track their own requests"],
], [34 * mm, 46 * mm, CONTENT_W - 80 * mm]))
story.append(Spacer(1, 4 * mm))
story.append(P(
    "Permissions are enforced in the app and on the server. If someone changes device or "
    "role, ask them to sign in again so the new permissions take effect."
))
story.append(PageBreak())

# 18 Departments
story += H1("Departments and approvals", "18", "Route requests correctly")
story.append(P(
    "Departments connect people, stock and approval. Each department can have one or more "
    "approvers; a requisition follows that department's route before it reaches the "
    "storekeeper."
))
story.append(H2("Create a department"))
story.append(steps([
    "Open <b>Settings → Departments &amp; approvers</b>, or the Departments action on the inventory screen.",
    "Select <b>New department</b> and enter the name.",
    "Add the approvers in the order they should review requests.",
    "Save. The department is now available when adding items and raising requisitions.",
]))
story.append(H2("Approval order"))
story.append(P(
    "Approvers are asked in sequence. The request stays with the first approver until they "
    "act, then moves to the next. Administrators can approve for everyone when a step is "
    "blocked, but the audit trail records that shortcut."
))
story.append(H2("Approval route at a glance"))
story.append(flow(["Requester", "Approver 1", "Approver 2", "Storekeeper", "Issued"]))
story.append(Spacer(1, 4 * mm))
story.append(H2("When the team changes"))
story += B([
    "Replace an approver when a head of department leaves or changes role.",
    "Keep at least one active approver in every department used by staff.",
    "Tell staff when the route changes so they know who will see their request.",
])
story.append(callout(
    "At least one approver",
    "A department without an approver can leave requests stuck. Check the approver list "
    "at the start of each term and when staff change roles.",
    "warning",
))
story.append(PageBreak())

# 19 Files and audit
story += H1("Files and audit", "19", "Evidence you can trust")
story.append(P(
    "Kontaa keeps a record of important actions and a file area for documents shared "
    "through the school account. Together they help you answer questions months later."
))
story.append(H2("Audit trail"))
story.append(P(
    "The audit view lists who created, changed, approved, issued or archived a record, "
    "with a timestamp. Use it to investigate a discrepancy or to prepare for an inspection. "
    "Audit entries are read-only."
))
story.append(H2("Files"))
story.append(P(
    "The Files screen shows documents available to the school, such as supplier invoices, "
    "delivery notes or signed requisition forms. Select a file to preview it, open it in "
    "its default app, reveal it in the folder, or delete it if you have permission."
))
story.append(H2("What the audit trail records"))
story.append(data_table([
    ["Action", "Example"],
    ["Created", "A new item, supplier, account or requisition."],
    ["Changed", "An item's cost, reorder level or department."],
    ["Approved / rejected", "A decision on a requisition, with the approver and time."],
    ["Issued", "Stock handed over, with the quantity and the storekeeper."],
    ["Adjusted", "A physical count correction, with the reason."],
    ["Archived", "An item or account removed from everyday use."],
], [42 * mm, CONTENT_W - 42 * mm]))
story.append(H2("Keeping evidence usable"))
story += B([
    "Name the file with the date and the movement or requisition reference.",
    "Prefer PDF or a clear photo over an editable document.",
    "Keep the original; delete duplicates, not the only copy.",
    "Never store passwords or personal information that is not needed for the record.",
])
story.append(callout(
    "Attach the evidence",
    "When a delivery is disputed, a delivery note or invoice is more useful than a "
    "recollection. Store the document with the same reference used in the movement.",
    "tip",
))
story.append(PageBreak())

# 20 Offline sync
story += H1("Offline work and sync", "20", "Keep working without a connection")
story.append(P(
    "Kontaa is offline-first. You can keep recording movements and requests when the "
    "internet drops; changes are saved on the device and sent to the server when the "
    "connection returns."
))
story.append(H2("What happens offline"))
story += B([
    "New movements, items and requisitions are saved locally and marked for sync.",
    "The app shows a sync indicator when there are unsent changes.",
    "Reads continue from the local copy of the school data.",
    "Licence checks may be delayed, but the grace period allows normal work to continue.",
])
story.append(H2("Check sync health"))
story.append(P(
    "Open <b>Sync</b> from the sidebar. The screen shows the last successful sync, pending "
    "changes and any errors. If a change is stuck, read the error before retrying; a "
    "permission or validation problem will not fix itself."
))
story.append(H2("Resolve a conflict"))
story.append(P(
    "If two devices change the same record, Kontaa keeps the latest valid version and "
    "records the conflict. Check the audit trail, confirm the correct quantity on the "
    "shelf, and use <b>Update stock</b> if a correction is needed."
))
story.append(callout(
    "Do not uninstall to fix sync",
    "Uninstalling can remove unsynced local data. Try Sync, then sign out and back in, "
    "before removing the app. Ask for support if the error persists.",
    "danger",
))
story.append(PageBreak())

# 21 Licence
story += H1("Licence and plan", "21", "Keep the school running")
story.append(P(
    "A licence identifies the school, the plan and the number of devices that can use "
    "Kontaa. The Licence screen shows the current status and the actions available to "
    "administrators."
))
story.append(shot("09-licence.png", "The licence screen: status, plan, seats, features and renewal actions.", 164 * mm))
story.append(H2("What the screen shows"))
story += B([
    "<b>Status</b>: active, in grace, expired or unlicensed.",
    "<b>Plan</b>: the features included with the school's subscription.",
    "<b>Seats</b>: how many devices the licence allows and how many are in use.",
    "<b>School and machine</b>: the account the licence belongs to and the device it is bound to.",
    "<b>Features</b>: the modules enabled for the plan.",
])
story.append(H2("Grace and warnings"))
story.append(P(
    "When a licence expires, Kontaa enters a 14-day grace period so the school can keep "
    "working while renewal is arranged. A warning appears 30 days before expiry. During "
    "grace, reads and local work continue; cloud sync may wait until the licence is "
    "renewed."
))
story.append(PageBreak())

# 22 Mobile money
story += H1("Mobile money and activation", "22", "Renew and activate")
story.append(P(
    "Administrators can renew from the Licence screen and pay with mobile money. The app "
    "confirms the payment with the licensing server and activates the device automatically."
))
story.append(steps([
    "Open <b>Licence</b> and review the plan and number of seats.",
    "Select <b>Renew</b> and choose the plan and duration.",
    "Enter the mobile money phone number and confirm the payment request.",
    "Approve the prompt on the phone. Keep Kontaa open while it waits for confirmation.",
    "When payment is confirmed, the licence activates and the device is bound to the school.",
]))
story.append(H2("If activation does not arrive"))
story += B([
    "Wait for the payment confirmation SMS, then select <b>Check again</b> on the Licence screen.",
    "Confirm that the phone number used for payment matches the one entered in Kontaa.",
    "Check that the device has a connection and that the date and time are correct.",
    "If the payment succeeded but the licence is still inactive, contact support with the payment reference.",
])
story.append(H2("What the payment covers"))
story += B([
    "The plan and duration you choose on the Licence screen.",
    "The number of devices (seats) allowed to use the school account.",
    "The modules included in the plan, such as requisitions or reports.",
    "Updates and support for the licensed period.",
])
story.append(H2("Changing seats"))
story.append(P(
    "If a device is replaced, sign out of Kontaa on the old device before signing in on the "
    "new one. To add seats, renew with the larger plan; the extra seats become available "
    "when the payment is confirmed."
))
story.append(callout(
    "One licence, one school",
    "Do not share a licence key between schools. Each school needs its own licence so "
    "that data, seats and support remain separate.",
    "warning",
))
story.append(PageBreak())

# 23 Updates
story += H1("Updates", "23", "Stay on the current version")
story.append(P(
    "Kontaa checks for updates when it starts and from the Settings screen. Updates "
    "include fixes, new reports and security improvements, so install them when it is "
    "convenient."
))
story.append(steps([
    "Open <b>Settings</b> and find the version card.",
    "Select <b>Check for updates</b>.",
    "If an update is available, review the version and notes, then select <b>Download</b>.",
    "When the download finishes, close Kontaa and run the installer, or follow the in-app prompt.",
]))
story.append(H2("Before you update"))
story += B([
    "Finish or sync any pending movements.",
    "Keep the device connected and plugged in for a large download.",
    "Note the current version in case you need to report a problem.",
])
story.append(H2("Understanding version numbers"))
story.append(data_table([
    ["Example", "Meaning"],
    ["1.6.2", "The release version. A change in the last number is usually a fix or small update."],
    ["1.6.2+1602", "The build number used by the installer. It always increases."],
    ["Latest", "The newest release published for your platform and licence."],
], [36 * mm, CONTENT_W - 36 * mm]))
story.append(Spacer(1, 2 * mm))
story.append(H2("If an update fails"))
story += B([
    "Close Kontaa completely, then run the installer again.",
    "Check that you have at least 500 MB of free disk space.",
    "On Windows, allow the installer through any security prompt.",
    "If the app still opens the old version, restart the computer and check Settings again.",
])
story.append(callout(
    "Automatic checks are not automatic installs",
    "Kontaa can check and download in the background, but the installer still needs your "
    "confirmation. This prevents an update from interrupting a stock count.",
    "note",
))
story.append(PageBreak())

# 24 Backup
story += H1("Backup and data safety", "24", "Protect the school's records")
story.append(P(
    "Kontaa keeps the school's data in the cloud account and a local copy on each device. "
    "The best protection is a working sync and a named person responsible for checking it."
))
story.append(H2("Daily habits"))
story += B([
    "Finish the day with no pending sync changes.",
    "Check that the last successful sync is recent.",
    "Keep at least one administrator account active and its email current.",
    "Export term reports and keep a copy in the school's records.",
])
story.append(H2("If a device is lost or replaced"))
story.append(P(
    "Sign in on the new device with the school account. Synced data returns from the "
    "server. If the old device held unsynced work, tell support immediately; a local "
    "copy may still be recoverable."
))
story.append(callout(
    "There is no separate backup button",
    "Kontaa relies on the cloud copy and sync health. Do not delete app data or "
    "uninstall the app to troubleshoot without first confirming that everything has "
    "synced.",
    "warning",
))
story.append(PageBreak())

# 25 Troubleshooting
story += H1("Troubleshooting", "25", "Quick fixes for common problems")
story.append(P(
    "Most problems have a simple cause. Check the message, the connection and your role "
    "before changing data."
))
story.append(data_table([
    ["Problem", "What to try"],
    ["Cannot sign in", "Check the email/username and password. Use Forgot password for cloud accounts. Confirm the account is active."],
    ["A button is missing", "Your role may not include that action. Ask an administrator to review your role."],
    ["Changes are not syncing", "Open Sync, check the error, confirm the connection and retry. Do not uninstall."],
    ["Stock looks wrong", "Open the item history, confirm the physical count, then use Update stock with a clear reason."],
    ["A request is stuck", "Check the department's approvers and the request history. An administrator can approve for everyone."],
    ["Licence expired", "Renew from Licence, complete mobile money, then Check again. Grace lasts 14 days."],
    ["Update will not install", "Close Kontaa, run the installer as the same user, and check free disk space."],
], [45 * mm, CONTENT_W - 45 * mm]))
story.append(Spacer(1, 3 * mm))
story.append(H2("Messages you may see"))
story.append(data_table([
    ["Message", "What it usually means"],
    ["Licence expired", "Renew, then use Check again. Reads and local work remain available during grace."],
    ["Not allowed", "Your role does not include this action. Ask an administrator."],
    ["Sync failed", "A change could not reach the server. Open Sync for the exact error."],
    ["Stock cannot go negative", "The quantity is larger than the balance. Check the shelf and recent movements."],
], [46 * mm, CONTENT_W - 46 * mm]))
story.append(Spacer(1, 4 * mm))
story.append(H2("Before contacting support"))
story.append(P(
    "Have the school name, device, app version, the exact error message and the time it "
    "happened. A screenshot is often the fastest way to explain the problem."
))
story.append(PageBreak())

# 26 Quick reference
story += H1("Quick reference", "26", "Everyday task paths")
story.append(P(
    "Keep this page near the store desk. Each path starts from the sidebar or the "
    "dashboard shortcut."
))
story.append(data_table([
    ["I want to…", "Go to"],
    ["Add a new item", "Inventory → Add item"],
    ["Import an existing list", "Inventory → Import items"],
    ["Receive a delivery", "Movements → Record movement → Receipt"],
    ["Issue stock to a department", "Movements → Record movement → Issue"],
    ["Correct a count", "Inventory → open item → Update stock"],
    ["Raise a request", "Requisitions → New requisition"],
    ["Approve a request", "Requisitions → Waiting on me"],
    ["Issue an approved request", "Requisitions → Ready to issue"],
    ["Print a requisition form", "Open request → Print form"],
    ["See stock value", "Reports → Inventory value"],
    ["Build a shopping list", "Reports → Low stock → Export"],
    ["Add a staff account", "Users → New staff account"],
    ["Renew the licence", "Licence → Renew"],
    ["Check for an update", "Settings → Check for updates"],
], [70 * mm, CONTENT_W - 70 * mm]))
story.append(Spacer(1, 4 * mm))
story.append(H2("Words used in Kontaa"))
story.append(data_table([
    ["Word", "Meaning"],
    ["Item", "A product or material tracked in the register."],
    ["Movement", "Any change to a stock balance, such as a receipt or issue."],
    ["Requisition", "A request for stock from a department."],
    ["Seat", "One device allowed to use the school's licence."],
    ["Grace period", "The 14 days after expiry when the school can still work locally."],
], [38 * mm, CONTENT_W - 38 * mm]))
story.append(Spacer(1, 4 * mm))
story.append(callout(
    "The golden rule",
    "If you are unsure, record the reason. A movement with a clear note can be explained; "
    "a silent edit cannot.",
    "tip",
))
# Back cover
story.append(NextPageTemplate("Back"))
story.append(PageBreak())
story.append(Spacer(1, 1))


def main():
    OUT.parent.mkdir(parents=True, exist_ok=True)
    doc = ManualDoc(
        str(OUT),
        pagesize=A4,
        leftMargin=MARGIN_X,
        rightMargin=MARGIN_X,
        topMargin=MARGIN_TOP,
        bottomMargin=MARGIN_BOTTOM,
        title="Kontaa User Manual",
        author="Kontaa",
        subject="A complete guide to Kontaa school stock management",
        creator="Kontaa",
    )
    doc.multiBuild(story)
    print(f"Wrote {OUT} ({OUT.stat().st_size / 1024 / 1024:.2f} MB)")


if __name__ == "__main__":
    main()
