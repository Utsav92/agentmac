// Creates synthetic documents for demo mode. Usage: swift Scripts/make_demo_files.swift <empty dir>
import AppKit
let root = URL(fileURLWithPath: CommandLine.arguments[1]), fm = FileManager.default
let papers = root.appendingPathComponent("Papers"), dl = root.appendingPathComponent("Downloads")
for d in [papers, dl] { try! fm.createDirectory(at: d, withIntermediateDirectories: true) }
func pdf(_ url: URL, _ pages: [String]) {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
    for t in pages {
        ctx.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        (t as NSString).draw(in: box.insetBy(dx: 60, dy: 60), withAttributes: [.font: NSFont.systemFont(ofSize: 15)])
        ctx.endPDFPage()
    }
    ctx.closePDF()
}
pdf(papers.appendingPathComponent("Solar Costs.pdf"), ["Solar Costs\n\nUtility-scale solar module prices fell 41 percent between 2021 and 2025 in this synthetic procurement dataset.", "Outlook\n\nThe report recommends signing supply contracts before June 30 to lock in current pricing."])
pdf(papers.appendingPathComponent("Offshore Wind.pdf"), ["Offshore Wind\n\nThe fictional Northwind array produced 12.4 terawatt hours last year, a record for the site.", "Risks\n\nCable maintenance caused 19 days of partial downtime."])
pdf(papers.appendingPathComponent("Grid Storage.pdf"), ["Grid Storage\n\nLithium iron phosphate batteries were chosen for all four pilot substations because of thermal stability.", "Next steps\n\nCommissioning of the fourth substation is due on September 15."])
for (name, body) in [("invoice_01.pdf", "Invoice 01. Amount due: 1,200."), ("lecture_notes.pdf", "Lecture notes on linear algebra.")] { pdf(dl.appendingPathComponent(name), [body]) }
try! Data("item,amount\nrent,1200\ncoffee,40\n".utf8).write(to: dl.appendingPathComponent("expenses.csv"))
func png(_ url: URL, _ lines: [String]) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1100, pixelsHigh: 520, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 1100, height: 520).fill()
    for (i, l) in lines.enumerated() { (l as NSString).draw(at: NSPoint(x: 60, y: 410 - i * 100), withAttributes: [.font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.black]) }
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}
png(dl.appendingPathComponent("project_design.png"), ["Homepage wireframe", "Header / Hero / Footer"])
png(dl.appendingPathComponent("screenshot_001.png"), ["Export failed", "Error 28: No space left on device", "Free at least 2.4 GB and try again"])
print("demo files in \(root.path)")
