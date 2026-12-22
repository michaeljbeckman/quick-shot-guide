import Foundation
import CoreGraphics
import CoreText

/// A sample guide whose screenshots are drawn by code: invented apps, generic screens,
/// no real people or companies. Used by tests, the export self-test and the preview.
public enum FixtureFactory {
    public struct Shot: Sendable {
        public enum Kind: Sendable { case mac, phone, tablet }
        public var app: String
        public var buttons: [String]
        public var highlighted: Int
        public var pixelSize: CGSize
        public var scale: CGFloat
        public var spoken: String
        /// A Mac window, an iPhone screen or an iPad screen.
        public var kind: Kind = .mac
        /// The screen's title on iPhone and iPad; the app's name when nil.
        public var title: String? = nil
        /// A second line under each button (iPhone rows).
        public var details: [String] = []
        /// A table: column titles, then rows. On iPhone, a titled list of two-part rows.
        public var columns: [String] = []
        public var rows: [[String]] = []
        /// Lines of text: a message, a note, a card. A line starting with "*" is a heading.
        public var lines: [String] = []
    }

    private static let invoices: [[String]] = [
        ["1042", "Brightwater Dental", "Nov 20, 2026", "$1,280.00", "Sent"],
        ["1041", "Cobalt Cycles", "Nov 18, 2026", "$640.00", "Paid"],
        ["1040", "Alder Supply", "Nov 12, 2026", "$2,115.50", "Overdue"],
        ["1039", "Fern Street Bakery", "Nov 9, 2026", "$312.75", "Paid"],
        ["1038", "Granite Peak Tours", "Nov 5, 2026", "$4,900.00", "Paid"],
        ["1037", "Harlow Design", "Nov 2, 2026", "$860.00", "Paid"],
        ["1036", "Brightwater Dental", "Oct 28, 2026", "$1,280.00", "Paid"],
        ["1035", "Juniper Landscaping", "Oct 21, 2026", "$1,745.00", "Paid"],
        ["1034", "Cobalt Cycles", "Oct 14, 2026", "$520.00", "Paid"],
        ["1033", "Kestrel Print Shop", "Oct 9, 2026", "$198.40", "Paid"],
        ["1032", "Alder Supply", "Oct 2, 2026", "$2,040.00", "Paid"],
        ["1031", "Lakeside Vet", "Sep 27, 2026", "$975.00", "Paid"],
        ["1030", "Harlow Design", "Sep 19, 2026", "$860.00", "Paid"],
        ["1029", "Marlow Electric", "Sep 12, 2026", "$3,310.00", "Paid"],
    ]

    public static let shots: [Shot] = [
        Shot(app: "Harbor Mail", buttons: ["New Message", "Reply", "Archive"], highlighted: 0,
             pixelSize: CGSize(width: 1200, height: 700), scale: 2,
             spoken: "Okay so um first you're gonna click the new message button, it's the little pencil up in the top left.",
             columns: ["From", "Subject", "Received"],
             rows: [["Dana Reyes", "Time-off request for December", "9:12 AM"],
                    ["Leo Park", "Shift swap on Friday?", "8:47 AM"],
                    ["Priya Shah", "Invoice 1042 is attached", "Yesterday"],
                    ["Marcus Bell", "New hire paperwork", "Yesterday"],
                    ["Ines Ortega", "Updated price list for January", "Monday"],
                    ["Tom Aldana", "Re: Delivery window", "Monday"],
                    ["Dana Reyes", "Keys for the back office", "Nov 16"],
                    ["Leo Park", "Schedule for Thanksgiving week", "Nov 15"]]),
        Shot(app: "Harbor Mail", buttons: ["To:", "Subject:", "Send"], highlighted: 0,
             pixelSize: CGSize(width: 900, height: 600), scale: 2,
             spoken: "And then just type the person's email address in the To field, uh, the one at the top.",
             lines: ["dana.reyes@harbor.example", "*Your time off is approved", "", "Hi Dana,",
                     "Your request for December 22 to 26 is approved.", "Leo is covering your Tuesday shift.", "",
                     "Thanks,", "Marcus"]),
        Shot(app: "Ledgerly", buttons: ["Invoices", "Customers", "Reports", "Settings", "Help"], highlighted: 0,
             pixelSize: CGSize(width: 500, height: 1400), scale: 2,
             spoken: "Uh so here in Ledgerly you click Invoices at the top, like, the second tab.",
             lines: ["*This month", "Sent    14", "Paid    11", "Overdue    2", "", "*Accounts", "Checking", "Savings", "Sales tax", "",
                     "*Reports", "Profit and loss", "Unpaid invoices", "Sales by customer"]),
        Shot(app: "Ledgerly", buttons: ["New Invoice", "Import", "Export", "Filter", "Print", "Share"], highlighted: 0,
             pixelSize: CGSize(width: 2800, height: 360), scale: 2,
             spoken: "Click New Invoice and and fill in the customer name, the date fills in by itself.",
             columns: ["Invoice", "Customer", "Date", "Amount", "Status"], rows: invoices),
        Shot(app: "Sundial Calendar", buttons: ["Repeat"], highlighted: 0,
             pixelSize: CGSize(width: 300, height: 200), scale: 2,
             spoken: "If it happens every week, click Repeat and choose Every Week from the list.",
             lines: ["Every Week"]),
        Shot(app: "Paperclip Notes", buttons: ["+", "Share", "Copy Link"], highlighted: 2,
             pixelSize: CGSize(width: 1000, height: 640), scale: 2,
             spoken: "To share a note you click the share button, the square with the arrow, and then pick Copy Link.",
             lines: ["*Opening checklist", "Unlock the front door and turn on the lights.", "Count the till and write the total on the sheet.",
                     "Start the espresso machine. It needs 15 minutes.", "Check the fridge is under 40 degrees.",
                     "Put the sign out by 7:00.", "", "*Closing checklist", "Run the end-of-day report.", "Lock the back door first."]),
        Shot(app: "System Settings", buttons: ["Wi-Fi", "Bluetooth", "Network", "Displays"], highlighted: 0,
             pixelSize: CGSize(width: 1400, height: 900), scale: 2,
             spoken: "So open System Settings and then in the sidebar on the left you want to click Wi-Fi.",
             columns: ["Network", "Security", "Signal"],
             rows: [["Office-5G", "WPA3", "Excellent"], ["Office-Guest", "WPA2", "Good"], ["Printer-Setup", "None", "Good"],
                    ["Warehouse", "WPA3", "Fair"], ["Front-Desk", "WPA3", "Excellent"], ["Conference-Room", "WPA2", "Good"]]),
        Shot(app: "Finder", buttons: ["Downloads", "Documents", "Desktop"], highlighted: 0,
             pixelSize: CGSize(width: 1100, height: 720), scale: 2,
             spoken: "In Finder go to the sidebar and click Downloads, that's where everything you downloaded ends up.",
             columns: ["Name", "Date Modified", "Size"],
             rows: [["Invoice-1042.pdf", "Today, 9:14 AM", "182 KB"], ["Price List 2027.xlsx", "Yesterday, 4:02 PM", "48 KB"],
                    ["Onboarding Checklist.pdf", "Nov 20, 2026", "96 KB"], ["Team Photo.heic", "Nov 18, 2026", "3.1 MB"],
                    ["Lease Renewal.docx", "Nov 12, 2026", "27 KB"], ["Logo-Final.png", "Nov 3, 2026", "412 KB"],
                    ["Payroll-October.csv", "Nov 1, 2026", "14 KB"], ["Floor Plan.pdf", "Oct 22, 2026", "1.2 MB"]]),
        Shot(app: "Ledgerly", buttons: ["Export", "CSV", "PDF"], highlighted: 1,
             pixelSize: CGSize(width: 800, height: 520), scale: 1,
             spoken: "Last thing, click Export, choose CSV, and it saves it to your Downloads folder, that's it.",
             columns: ["Invoice", "Customer", "Date", "Amount", "Status"], rows: invoices),
        Shot(app: "Sundial Calendar", buttons: ["Week", "Month", "Year"], highlighted: 0,
             pixelSize: CGSize(width: 1600, height: 1000), scale: 2,
             spoken: "Okay so to make an event you just double click on the time you want in the week view.",
             columns: ["", "Mon 23", "Tue 24", "Wed 25", "Thu 26", "Fri 27"],
             rows: [["8 AM", "", "", "Delivery", "", ""], ["9 AM", "Team standup", "", "Team standup", "", "Team standup"],
                    ["10 AM", "", "Vendor call", "", "Interview", ""], ["11 AM", "Payroll review", "", "", "", ""],
                    ["12 PM", "", "Lunch with Dana", "", "", "Lunch and learn"], ["1 PM", "", "", "Inventory count", "", ""],
                    ["2 PM", "New hire orientation", "", "", "Schedule review", ""], ["3 PM", "", "", "", "", "Close out the week"],
                    ["4 PM", "", "Bank run", "", "", ""], ["5 PM", "", "", "", "", ""]]),
    ]

    /// Screenshots the size an iPhone takes them (1179 x 2556 pixels, 3x), for the iPhone app's sample guide.
    public static let phoneShots: [Shot] = [
        Shot(app: "Crewboard", buttons: ["Requests", "Schedule", "Team", "Settings"], highlighted: 0,
             pixelSize: CGSize(width: 1179, height: 2556), scale: 3,
             spoken: "Open Crewboard and tap Requests, it's the first one at the top.",
             kind: .phone, details: ["3 waiting for you", "42 shifts this week", "12 people", "Hours, locations, notifications"],
             columns: ["Today"],
             rows: [["Opening shift", "6:00 AM · Dana"], ["Mid shift", "10:00 AM · Leo"], ["Closing shift", "2:00 PM · Priya"]]),
        Shot(app: "Crewboard", buttons: ["Time Off · Dana", "Shift Swap · Leo", "Time Off · Priya"], highlighted: 0,
             pixelSize: CGSize(width: 1179, height: 2556), scale: 3,
             spoken: "Tap the time off request you want to look at.",
             kind: .phone, title: "Requests",
             details: ["Dec 22 to Dec 26 · 5 days", "Friday close for Saturday open", "Jan 2 · 1 day"],
             columns: ["Answered this month"],
             rows: [["Time off · Marcus", "Approved"], ["Shift swap · Ines", "Approved"], ["Time off · Tom", "Declined"]]),
        Shot(app: "Crewboard", buttons: ["Approve", "Decline", "Message"], highlighted: 0,
             pixelSize: CGSize(width: 1179, height: 2556), scale: 3,
             spoken: "Check the dates, then tap Approve and they get a notification.",
             kind: .phone, title: "Time Off",
             columns: ["Who is working"],
             rows: [["Mon, Dec 21", "Dana, Leo, Priya"], ["Tue, Dec 22", "Leo, Priya, Marcus"], ["Wed, Dec 23", "Leo, Ines, Tom"]],
             lines: ["*Dana Reyes", "Dec 22 to Dec 26 · 5 days", "34 hours left this year", "Leo Park offered to cover Tuesday"]),
        Shot(app: "Crewboard", buttons: ["Schedule", "Requests", "Team"], highlighted: 0,
             pixelSize: CGSize(width: 1179, height: 2556), scale: 3,
             spoken: "Go to Schedule to make sure the shift is covered.",
             kind: .phone, details: ["Check Dec 22 to Dec 26", "2 waiting for you", "12 people"],
             columns: ["Tuesday, Dec 22"],
             rows: [["Opening shift", "Leo Park"], ["Mid shift", "Priya Shah"], ["Closing shift", "Open"]],
             lines: ["*Dana's time off is approved", "She has been notified."]),
    ]

    /// Screenshots the size an iPad takes them in landscape (2420 x 1668 pixels, 2x), for the iPad app's sample guide.
    public static let tabletShots: [Shot] = [
        Shot(app: "Crewboard", buttons: ["Requests", "Schedule", "Team", "Settings"], highlighted: 0,
             pixelSize: CGSize(width: 2420, height: 1668), scale: 2,
             spoken: "Open Crewboard and tap Requests, it's the first one at the top.",
             kind: .tablet, columns: ["Today", "Who", "Starts", "Ends"],
             rows: [["Opening shift", "Dana Reyes", "6:00 AM", "10:00 AM"], ["Mid shift", "Leo Park", "10:00 AM", "2:00 PM"],
                    ["Closing shift", "Priya Shah", "2:00 PM", "8:00 PM"], ["Delivery", "Marcus Bell", "7:30 AM", "9:00 AM"],
                    ["Front desk", "Ines Ortega", "9:00 AM", "5:00 PM"], ["Inventory count", "Tom Aldana", "1:00 PM", "3:00 PM"]]),
        Shot(app: "Crewboard", buttons: ["Time Off · Dana", "Shift Swap · Leo", "Time Off · Priya"], highlighted: 0,
             pixelSize: CGSize(width: 2420, height: 1668), scale: 2,
             spoken: "Tap the time off request you want to look at.",
             kind: .tablet, title: "Requests", columns: ["Request", "Dates", "Asked", "Status"],
             rows: [["Time off · Dana Reyes", "Dec 22 to Dec 26", "Today", "Waiting"],
                    ["Shift swap · Leo Park", "Friday close for Saturday open", "Today", "Waiting"],
                    ["Time off · Priya Shah", "Jan 2", "Yesterday", "Waiting"],
                    ["Time off · Marcus Bell", "Nov 27", "Nov 18", "Approved"],
                    ["Shift swap · Ines Ortega", "Nov 25 open for Nov 28 close", "Nov 16", "Approved"],
                    ["Time off · Tom Aldana", "Nov 30", "Nov 12", "Declined"]]),
        Shot(app: "Crewboard", buttons: ["Approve", "Decline", "Message"], highlighted: 0,
             pixelSize: CGSize(width: 2420, height: 1668), scale: 2,
             spoken: "Check the dates, then tap Approve and they get a notification.",
             kind: .tablet, title: "Time Off", columns: ["Day", "Opening", "Mid", "Closing"],
             rows: [["Mon, Dec 21", "Dana Reyes", "Leo Park", "Priya Shah"], ["Tue, Dec 22", "Leo Park", "Priya Shah", "Marcus Bell"],
                    ["Wed, Dec 23", "Leo Park", "Ines Ortega", "Tom Aldana"], ["Thu, Dec 24", "Priya Shah", "Marcus Bell", "Closed"]],
             lines: ["*Dana Reyes", "Dec 22 to Dec 26 · 5 days · 34 hours left this year", "Leo Park offered to cover Tuesday"]),
        Shot(app: "Crewboard", buttons: ["Schedule", "Week", "Month"], highlighted: 0,
             pixelSize: CGSize(width: 2420, height: 1668), scale: 2,
             spoken: "Go to Schedule to make sure the shift is covered.",
             kind: .tablet, title: "Schedule", columns: ["Shift", "Mon 21", "Tue 22", "Wed 23", "Thu 24", "Fri 25"],
             rows: [["Opening", "Dana", "Leo", "Leo", "Priya", "Closed"], ["Mid", "Leo", "Priya", "Ines", "Marcus", "Closed"],
                    ["Closing", "Priya", "Marcus", "Tom", "Closed", "Closed"], ["Delivery", "Marcus", "", "Marcus", "", ""],
                    ["Front desk", "Ines", "Ines", "Tom", "Tom", "Closed"]]),
    ]

    // MARK: Where things sit

    private static let blue = RGBA(hex: "2F6FEB")
    private static let ink = RGBA(hex: "1C1C1E")
    private static let grey = RGBA(hex: "8E8E93")
    private static let hairline = RGBA(hex: "D1D1D6")

    private static func pointSize(_ shot: Shot) -> CGSize {
        CGSize(width: shot.pixelSize.width / shot.scale, height: shot.pixelSize.height / shot.scale)
    }

    private static func width(_ text: String, _ size: CGFloat, _ weight: FontWeight = .regular) -> CGFloat {
        Typography.measure(text, family: .inter, weight: weight, size: size, width: 2000).width
    }

    /// Height of the card of lines on iPhone and iPad.
    private static func cardHeight(_ shot: Shot, line: CGFloat) -> CGFloat {
        shot.lines.isEmpty ? 0 : 16 + CGFloat(shot.lines.count) * line + 12
    }

    /// The top of the content and the frame of each button, in points from the top left.
    private static func frames(_ shot: Shot) -> (top: CGFloat, buttons: [CGRect]) {
        let size = pointSize(shot)
        var rects: [CGRect] = []
        switch shot.kind {
        case .mac:
            let bar = min(28, size.height * 0.2)
            let vertical = size.height > size.width
            var cursor = CGPoint(x: 12, y: bar + 12)
            for title in shot.buttons {
                let textW = Typography.measure(title, family: .inter, weight: .regular, size: 12, width: 400).width
                let r = CGRect(x: cursor.x, y: cursor.y, width: vertical ? size.width - 24 : textW + 24, height: 26)
                rects.append(r)
                if vertical { cursor.y += 36 } else { cursor.x += r.width + 10 }
            }
            return (bar, rects)
        case .phone:
            var y: CGFloat = 116
            if !shot.lines.isEmpty { y += cardHeight(shot, line: 24) + 14 }
            for _ in shot.buttons {
                let r = CGRect(x: 16, y: y, width: size.width - 32, height: shot.details.isEmpty ? 50 : 62)
                rects.append(r)
                y += r.height + 10
            }
            return (116, rects)
        case .tablet:
            var x: CGFloat = 24
            for title in shot.buttons {
                let r = CGRect(x: x, y: 92, width: width(title, 15, .semibold) + 40, height: 38)
                rects.append(r)
                x += r.width + 10
            }
            return (150, rects)
        }
    }

    /// Where `image(_:)` draws the highlighted button, in unit coordinates (top-left origin).
    public static func highlightedUnitRect(_ shot: Shot) -> CGRect {
        let size = pointSize(shot)
        let rects = frames(shot).buttons
        guard rects.indices.contains(shot.highlighted) else { return CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.1) }
        let r = rects[shot.highlighted]
        return CGRect(x: r.minX / size.width, y: r.minY / size.height, width: r.width / size.width, height: r.height / size.height)
    }

    /// Sample markup: a click marker, an arrow, and a box with a number, on the highlighted buttons.
    static func sampleMarks(step i: Int, shot: Shot) -> [Mark] {
        let r = highlightedUnitRect(shot)
        let mid = CGPoint(x: r.midX, y: r.midY)
        switch i {
        case 0: return [Mark(kind: .click, start: mid)]
        case 2: return [Mark(kind: .arrow, start: CGPoint(x: min(r.midX + 0.2, 0.92), y: min(r.maxY + 0.25, 0.92)),
                             end: CGPoint(x: r.midX, y: r.maxY + 0.01))]
        case 4: return [Mark(kind: .box, start: CGPoint(x: r.minX - 0.01, y: r.minY - 0.02), end: CGPoint(x: r.maxX + 0.01, y: r.maxY + 0.02)),
                        Mark(kind: .number, start: CGPoint(x: r.maxX + 0.03, y: r.minY), number: 1)]
        default: return []
        }
    }

    /// Draws one fixture screenshot: an invented app with the kind of content a real one has.
    public static func image(_ shot: Shot) -> CGImage? {
        let w = Int(shot.pixelSize.width), h = Int(shot.pixelSize.height)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let s = shot.scale
        ctx.scaleBy(x: s, y: s)
        let size = CGSize(width: CGFloat(w) / s, height: CGFloat(h) / s)
        // Flip to top-left coordinates.
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        switch shot.kind {
        case .mac: drawMac(shot, size, ctx)
        case .phone: drawPhone(shot, size, ctx)
        case .tablet: drawTablet(shot, size, ctx)
        }
        return ctx.makeImage()
    }

    private static func fill(_ rect: CGRect, _ color: RGBA, radius: CGFloat = 0, stroke: RGBA? = nil, in ctx: CGContext) {
        let path = CGPath(roundedRect: rect, cornerWidth: min(radius, rect.width / 2, rect.height / 2),
                          cornerHeight: min(radius, rect.width / 2, rect.height / 2), transform: nil)
        ctx.setFillColor(color.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        if let stroke {
            ctx.setStrokeColor(stroke.cgColor)
            ctx.setLineWidth(0.5)
            ctx.addPath(path)
            ctx.strokePath()
        }
    }

    /// One line of text, cut off at `clip` when it is given.
    private static func label(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: FontWeight = .regular,
                              color: RGBA, clip: CGRect? = nil, in ctx: CGContext) {
        guard !text.isEmpty else { return }
        ctx.saveGState()
        if let clip { ctx.clip(to: clip) }
        let box = TextBox(frame: CGRect(x: x, y: y, width: 2000, height: size * 1.5), string: text, family: .inter,
                          weight: weight, size: size, color: color, alignment: .left, role: .caption, centeredVertically: false)
        PageRenderer.drawText(box, in: ctx)
        ctx.restoreGState()
    }

    /// A status word in its usual colour.
    private static func tint(_ text: String) -> RGBA {
        switch text {
        case "Paid", "Approved", "Excellent": RGBA(hex: "248A3D")
        case "Overdue", "Declined", "Open": RGBA(hex: "D70015")
        case "Sent", "Waiting": RGBA(hex: "B25000")
        default: ink
        }
    }

    /// A table on a white panel: a header, then as many rows as fit.
    private static func drawTable(_ shot: Shot, in rect: CGRect, header: CGFloat, row: CGFloat, size: CGFloat, radius: CGFloat, in ctx: CGContext) {
        guard !shot.columns.isEmpty, rect.height >= header + row else { return }
        fill(rect, RGBA(hex: "FFFFFF"), radius: radius, stroke: hairline, in: ctx)
        // Each column is as wide as its longest text asks for, within limits. A calendar has a narrow first
        // column and equal days.
        let narrowFirst = shot.columns.first?.isEmpty ?? false
        let shares: [CGFloat] = shot.columns.indices.map { i in
            if narrowFirst { return i == 0 ? 0.5 : 1 }
            let longest = ([shot.columns[i]] + shot.rows.compactMap { $0.indices.contains(i) ? $0[i] : nil }).map(\.count).max() ?? 8
            return CGFloat(min(max(longest, 8), 30))
        }
        let total = shares.reduce(0, +)
        let pad = size
        var xs: [CGFloat] = [], x = rect.minX
        for share in shares { xs.append(x); x += rect.width * share / total }
        xs.append(rect.maxX)
        for (i, title) in shot.columns.enumerated() {
            let cell = CGRect(x: xs[i], y: rect.minY, width: xs[i + 1] - xs[i], height: header)
            label(title, x: cell.minX + pad, y: cell.midY - size * 0.62, size: size - 1, weight: .semibold, color: grey,
                  clip: cell.insetBy(dx: 4, dy: 0), in: ctx)
        }
        var y = rect.minY + header
        for cells in shot.rows where y + row <= rect.maxY - 1 {
            fill(CGRect(x: rect.minX, y: y, width: rect.width, height: 0.5), RGBA(hex: "E5E5EA"), in: ctx)
            for (i, text) in cells.enumerated() where i < shot.columns.count {
                let cell = CGRect(x: xs[i], y: y, width: xs[i + 1] - xs[i], height: row)
                if narrowFirst && i > 0 && !text.isEmpty {
                    // A calendar event: a tinted block.
                    fill(cell.insetBy(dx: 3, dy: 3), RGBA(hex: "2F6FEB").mixed(with: RGBA(hex: "FFFFFF"), 0.82), radius: 4, in: ctx)
                    label(text, x: cell.minX + 9, y: cell.midY - size * 0.62, size: size - 0.5, weight: .semibold, color: RGBA(hex: "1F4FB2"),
                          clip: cell.insetBy(dx: 5, dy: 0), in: ctx)
                } else {
                    label(text, x: cell.minX + pad, y: cell.midY - size * 0.62, size: size, weight: i == 0 && !narrowFirst ? .semibold : .regular,
                          color: i == 0 && narrowFirst ? grey : tint(text), clip: cell.insetBy(dx: 4, dy: 0), in: ctx)
                }
            }
            y += row
        }
    }

    private static func drawButtons(_ shot: Shot, _ rects: [CGRect], radius: CGFloat, size: CGFloat, weight: FontWeight, in ctx: CGContext) {
        for (i, title) in shot.buttons.enumerated() where rects.indices.contains(i) {
            let r = rects[i], on = i == shot.highlighted
            fill(r, on ? blue : RGBA(hex: "FFFFFF"), radius: radius, stroke: hairline, in: ctx)
            let detail = shot.details.indices.contains(i) ? shot.details[i] : ""
            if shot.kind == .phone {
                let ty = detail.isEmpty ? r.midY - size * 0.62 : r.minY + 11
                label(title, x: r.minX + 16, y: ty, size: size, weight: weight, color: on ? RGBA(hex: "FFFFFF") : ink, clip: r, in: ctx)
                label(detail, x: r.minX + 16, y: r.minY + 34, size: 13, color: on ? RGBA(hex: "FFFFFF").mixed(with: blue, 0.2) : grey, clip: r, in: ctx)
                label("›", x: r.maxX - 24, y: r.midY - 13, size: 20, color: on ? RGBA(hex: "FFFFFF") : RGBA(hex: "C7C7CC"), in: ctx)
            } else {
                let tw = width(title, size, weight)
                label(title, x: r.midX - tw / 2, y: r.midY - size * 0.62, size: size, weight: weight, color: on ? RGBA(hex: "FFFFFF") : ink, in: ctx)
            }
        }
    }

    /// Lines of text; a line starting with "*" is a heading.
    private static func drawLines(_ lines: [String], x: CGFloat, y: CGFloat, size: CGFloat, spacing: CGFloat, headingSize: CGFloat,
                                  clip: CGRect, in ctx: CGContext) {
        var y = y
        for line in lines {
            if y + spacing > clip.maxY { break }
            if line.hasPrefix("*") {
                label(String(line.dropFirst()), x: x, y: y, size: headingSize, weight: .semibold, color: ink, clip: clip, in: ctx)
            } else {
                label(line, x: x, y: y, size: size, color: RGBA(hex: "3A3A3C"), clip: clip, in: ctx)
            }
            y += spacing
        }
    }

    private static func drawMac(_ shot: Shot, _ size: CGSize, _ ctx: CGContext) {
        let (bar, rects) = frames(shot)
        let window = CGRect(origin: .zero, size: size)
        fill(window, RGBA(hex: "F5F5F7"), in: ctx)
        fill(CGRect(x: 0, y: 0, width: size.width, height: bar), RGBA(hex: "E8E8ED"), in: ctx)
        for (i, hex) in ["FF5F57", "FEBC2E", "28C840"].enumerated() {
            ctx.setFillColor(RGBA(hex: hex).cgColor)
            ctx.fillEllipse(in: CGRect(x: 10 + CGFloat(i) * 16, y: bar / 2 - 5, width: 10, height: 10))
        }
        label(shot.app, x: 64, y: bar / 2 - 7, size: 12, weight: .semibold, color: RGBA(hex: "3A3A3C"), in: ctx)
        drawButtons(shot, rects, radius: 6, size: 12, weight: .regular, in: ctx)
        let vertical = size.height > size.width
        if vertical {
            // A sidebar: the rest of it under the buttons.
            let top = (rects.last?.maxY ?? bar) + 22
            var y = top
            for line in shot.lines {
                if y + 22 > size.height - 8 { break }
                if line.hasPrefix("*") {
                    label(line.dropFirst().uppercased(), x: 16, y: y + 2, size: 10.5, weight: .semibold, color: grey, clip: window, in: ctx)
                } else {
                    label(line, x: 16, y: y, size: 12.5, color: RGBA(hex: "3A3A3C"), clip: window, in: ctx)
                }
                y += 24
            }
            return
        }
        let content = CGRect(x: 12, y: bar + 52, width: size.width - 24, height: size.height - bar - 64)
        if !shot.columns.isEmpty {
            drawTable(shot, in: content, header: 22, row: 26, size: 11.5, radius: 8, in: ctx)
        } else if !shot.lines.isEmpty, content.height >= 16 {
            if content.height >= 80 { fill(content, RGBA(hex: "FFFFFF"), radius: 8, stroke: hairline, in: ctx) }
            let inset: CGFloat = content.height >= 80 ? 14 : 2
            drawLines(shot.lines, x: content.minX + inset, y: content.minY + inset - 2, size: 13, spacing: 21, headingSize: 14,
                      clip: content.insetBy(dx: 4, dy: 0), in: ctx)
        }
    }

    /// The clock and battery along the top of an iPhone or iPad screen.
    private static func drawStatus(_ size: CGSize, clockX: CGFloat, y: CGFloat, clock: CGFloat, in ctx: CGContext) {
        label("9:41", x: clockX, y: y, size: clock, weight: .semibold, color: ink, in: ctx)
        let battery = CGRect(x: size.width - clockX - 26, y: y + clock * 0.22, width: 25, height: clock * 0.72)
        ctx.setStrokeColor(grey.cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: battery, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
        ctx.strokePath()
        fill(battery.insetBy(dx: 2, dy: 2), ink, radius: 2, in: ctx)
        fill(CGRect(x: battery.maxX + 1.5, y: battery.midY - 2, width: 1.5, height: 4), grey, radius: 1, in: ctx)
        for i in 0..<4 {
            let barH = 4 + CGFloat(i) * 2.2
            fill(CGRect(x: battery.minX - 34 + CGFloat(i) * 5, y: battery.maxY - barH, width: 3.2, height: barH), ink, radius: 1, in: ctx)
        }
    }

    /// A titled list of two-part rows on one white card, as far as it fits above `bottom`.
    private static func drawList(_ shot: Shot, x: CGFloat, y: CGFloat, width w: CGFloat, bottom: CGFloat, in ctx: CGContext) {
        guard let title = shot.columns.first, !shot.rows.isEmpty, y + 30 + 46 <= bottom else { return }
        label(title.uppercased(), x: x + 16, y: y, size: 12.5, weight: .semibold, color: grey, in: ctx)
        let rowH: CGFloat = 46
        let count = min(shot.rows.count, Int((bottom - y - 26) / rowH))
        let card = CGRect(x: x, y: y + 24, width: w, height: CGFloat(count) * rowH)
        fill(card, RGBA(hex: "FFFFFF"), radius: 14, in: ctx)
        for (i, cells) in shot.rows.prefix(count).enumerated() {
            let ry = card.minY + CGFloat(i) * rowH
            if i > 0 { fill(CGRect(x: card.minX + 16, y: ry, width: card.width - 16, height: 0.5), RGBA(hex: "E5E5EA"), in: ctx) }
            label(cells.first ?? "", x: card.minX + 16, y: ry + 14, size: 15, color: ink, clip: card, in: ctx)
            if cells.count > 1 {
                let tw = width(cells[1], 15)
                label(cells[1], x: card.maxX - 16 - tw, y: ry + 14, size: 15, color: tint(cells[1]) == ink ? grey : tint(cells[1]), clip: card, in: ctx)
            }
        }
    }

    private static func drawPhone(_ shot: Shot, _ size: CGSize, _ ctx: CGContext) {
        let (top, rects) = frames(shot)
        fill(CGRect(origin: .zero, size: size), RGBA(hex: "F2F2F7"), in: ctx)
        drawStatus(size, clockX: 32, y: 18, clock: 16, in: ctx)
        label(shot.title ?? shot.app, x: 16, y: 60, size: 30, weight: .bold, color: ink, in: ctx)
        if !shot.lines.isEmpty {
            let card = CGRect(x: 16, y: top, width: size.width - 32, height: cardHeight(shot, line: 24))
            fill(card, RGBA(hex: "FFFFFF"), radius: 14, in: ctx)
            drawLines(shot.lines, x: card.minX + 16, y: card.minY + 14, size: 14, spacing: 24, headingSize: 17, clip: card, in: ctx)
        }
        drawButtons(shot, rects, radius: 14, size: 16, weight: .semibold, in: ctx)
        // The tab bar, with the first tab chosen.
        let tabTop = size.height - 84
        drawList(shot, x: 16, y: (rects.last?.maxY ?? top) + 26, width: size.width - 32, bottom: tabTop - 12, in: ctx)
        fill(CGRect(x: 0, y: tabTop, width: size.width, height: 84), RGBA(hex: "FFFFFF"), in: ctx)
        fill(CGRect(x: 0, y: tabTop, width: size.width, height: 0.5), hairline, in: ctx)
        let tabs = ["Home", "Requests", "Schedule", "Team"]
        let tabW = size.width / CGFloat(tabs.count)
        for (i, name) in tabs.enumerated() {
            let cx = tabW * (CGFloat(i) + 0.5), color = i == 0 ? blue : grey
            fill(CGRect(x: cx - 12, y: tabTop + 10, width: 24, height: 24), color, radius: 7, in: ctx)
            label(name, x: cx - width(name, 10.5, .semibold) / 2, y: tabTop + 39, size: 10.5, weight: .semibold, color: color, in: ctx)
        }
        fill(CGRect(x: size.width / 2 - 67, y: size.height - 13, width: 134, height: 5), ink, radius: 2.5, in: ctx)
    }

    private static func drawTablet(_ shot: Shot, _ size: CGSize, _ ctx: CGContext) {
        let (top, rects) = frames(shot)
        fill(CGRect(origin: .zero, size: size), RGBA(hex: "F2F2F7"), in: ctx)
        drawStatus(size, clockX: 24, y: 9, clock: 13, in: ctx)
        label(shot.title ?? shot.app, x: 24, y: 38, size: 30, weight: .bold, color: ink, in: ctx)
        drawButtons(shot, rects, radius: 19, size: 15, weight: .semibold, in: ctx)
        var y = top
        if !shot.lines.isEmpty {
            let card = CGRect(x: 24, y: y, width: size.width - 48, height: cardHeight(shot, line: 30))
            fill(card, RGBA(hex: "FFFFFF"), radius: 16, in: ctx)
            drawLines(shot.lines, x: card.minX + 20, y: card.minY + 15, size: 16, spacing: 30, headingSize: 22, clip: card, in: ctx)
            y = card.maxY + 18
        }
        drawTable(shot, in: CGRect(x: 24, y: y, width: size.width - 48, height: size.height - y - 30), header: 40, row: 52, size: 16,
                  radius: 16, in: ctx)
    }

    static func drawLabel(_ text: String, at p: CGPoint, size: CGFloat, weight: FontWeight, color: RGBA, in ctx: CGContext) {
        label(text, x: p.x, y: p.y, size: size, weight: weight, color: color, in: ctx)
    }

    /// The sample guide with screenshots in memory.
    public static func guide(stepCount: Int = 10, captionMode: CaptionMode = .short, styleID: String = StyleID.clean)
        -> (guide: Guide, images: [Int: CGImage]) {
        var guide = Guide(title: "Send an Invoice from Ledgerly", createdAt: Date(timeIntervalSince1970: 1_794_960_000),
                          updatedAt: Date(timeIntervalSince1970: 1_794_960_000), styleID: styleID, captionMode: captionMode)
        var images: [Int: CGImage] = [:]
        for i in 0..<stepCount {
            let shot = shots[i % shots.count]
            let cleaned = CaptionRules.clean(shot.spoken)
            // Full captions use smart text: step 4 is written by hand to show a bullet and a tip.
            let full = i == 3
                ? StepText.compose(action: "Click New Invoice.", bullets: ["Fill in the customer name."], tip: "The date fills in by itself.")
                : StepText.structure(shot.spoken)
            guide.steps.append(Step(imageFile: "fixture-\(i).png", pixelSize: shot.pixelSize, scale: shot.scale,
                                    spoken: shot.spoken, short: cleaned, full: full,
                                    blurs: i == 1 ? [CGRect(x: 0.045, y: 0.295, width: 0.47, height: 0.072)] : [],
                                    marks: sampleMarks(step: i, shot: shot)))
            if let img = image(shot) { images[i] = img }
        }
        return (guide, images)
    }

    /// Writes the sample guide into a store, as if it had been captured.
    @discardableResult
    public static func install(into store: GuideStore, stepCount: Int = 10) throws -> Guide {
        var (guide, images) = guide(stepCount: stepCount)
        return try write(&guide, images: images, into: store)
    }

    /// Writes a sample guide made from the given screenshots (`phoneShots`, `tabletShots`) into a store.
    @discardableResult
    public static func install(_ sample: [Shot], title: String, into store: GuideStore) throws -> Guide {
        var guide = Guide(title: title, styleID: StyleID.clean, layout: GuideLayout.auto.rawValue)
        var images: [Int: CGImage] = [:]
        for (i, shot) in sample.enumerated() {
            guide.steps.append(Step(imageFile: "sample-\(i).png", pixelSize: shot.pixelSize, scale: shot.scale, spoken: shot.spoken,
                                    short: CaptionRules.clean(shot.spoken), full: StepText.structure(shot.spoken)))
            if let img = image(shot) { images[i] = img }
        }
        return try write(&guide, images: images, into: store)
    }

    private static func write(_ guide: inout Guide, images: [Int: CGImage], into store: GuideStore) throws -> Guide {
        guide.id = UUID()
        for i in guide.steps.indices {
            if let img = images[i], let png = ImageProcessing.pngData(img) {
                guide.steps[i].imageFile = try store.writeImage(png, guideID: guide.id)
            }
        }
        try store.save(guide)
        return guide
    }
}
