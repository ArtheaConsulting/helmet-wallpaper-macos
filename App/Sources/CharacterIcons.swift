import AppKit

/// Crisp, Apple-HIG Retina template icons for all 4 selectable characters ("dj", "singer", "poupou", "pop").
/// Drawn on a 24x24 virtual grid with bold silhouettes and wide negative-space cutouts so each character
/// stays instantly recognizable at 18–20 pt in both Light and Dark macOS Menu Bars.
func makeCharacterMenuBarIcon(model: String, size: NSSize = NSSize(width: 20, height: 20)) -> NSImage {
    let img = NSImage(size: size, flipped: false) { rect in
        let sx = rect.width / 24.0
        let sy = rect.height / 24.0
        let xform = NSAffineTransform()
        xform.scaleX(by: sx, yBy: sy)
        xform.concat()

        NSColor.black.setFill()
        NSColor.black.setStroke()

        switch model {
        case "singer":
            drawSingerIcon()
        case "poupou":
            drawPoupouIcon()
        case "pop":
            drawPopIcon()
        default:
            drawDJIcon()
        }
        return true
    }
    img.isTemplate = true
    return img
}

/// Backward-compatible alias used in Settings header
func makeHelmetGlyphImage(model: String = "dj", size: NSSize = NSSize(width: 20, height: 20)) -> NSImage {
    makeCharacterMenuBarIcon(model: model, size: size)
}

// MARK: - 1. Casque DJ (Aerodynamic dome + angular chiseled jaw + bold slanted wedge eyes)
private func drawDJIcon() {
    // Sleek elongated helmet with chiseled angular chin
    let shell = NSBezierPath()
    shell.move(to: NSPoint(x: 9.2, y: 1.4))
    shell.line(to: NSPoint(x: 14.8, y: 1.4))
    shell.line(to: NSPoint(x: 18.6, y: 6.2))
    shell.curve(to: NSPoint(x: 19.3, y: 14.2),
                controlPoint1: NSPoint(x: 19.3, y: 8.4),
                controlPoint2: NSPoint(x: 19.5, y: 11.4))
    shell.curve(to: NSPoint(x: 12.0, y: 22.8),
                controlPoint1: NSPoint(x: 19.1, y: 19.4),
                controlPoint2: NSPoint(x: 16.2, y: 22.8))
    shell.curve(to: NSPoint(x: 4.7, y: 14.2),
                controlPoint1: NSPoint(x: 7.8, y: 22.8),
                controlPoint2: NSPoint(x: 4.9, y: 19.4))
    shell.curve(to: NSPoint(x: 5.4, y: 6.2),
                controlPoint1: NSPoint(x: 4.5, y: 11.4),
                controlPoint2: NSPoint(x: 4.7, y: 8.4))
    shell.close()
    shell.fill()

    // Prominent side headphone cups
    NSBezierPath(roundedRect: NSRect(x: 1.2, y: 7.6, width: 2.7, height: 7.6), xRadius: 1.35, yRadius: 1.35).fill()
    NSBezierPath(roundedRect: NSRect(x: 20.1, y: 7.6, width: 2.7, height: 7.6), xRadius: 1.35, yRadius: 1.35).fill()

    // Negative-space cutouts
    NSGraphicsContext.current?.compositingOperation = .destinationOut

    // Crisp brow seam separating dome from visor
    let brow = NSBezierPath()
    brow.move(to: NSPoint(x: 4.4, y: 15.2))
    brow.curve(to: NSPoint(x: 19.6, y: 15.2),
               controlPoint1: NSPoint(x: 9.2, y: 13.4),
               controlPoint2: NSPoint(x: 14.8, y: 13.4))
    brow.lineWidth = 1.05
    brow.lineCapStyle = .round
    brow.stroke()

    // Bold aggressive slanted wedge eyes (high contrast at 18pt!)
    let leftEye = NSBezierPath()
    leftEye.move(to: NSPoint(x: 5.8, y: 12.6))
    leftEye.line(to: NSPoint(x: 10.6, y: 10.3))
    leftEye.line(to: NSPoint(x: 11.0, y: 8.4))
    leftEye.line(to: NSPoint(x: 6.2, y: 10.0))
    leftEye.close()
    leftEye.fill()

    let rightEye = NSBezierPath()
    rightEye.move(to: NSPoint(x: 18.2, y: 12.6))
    rightEye.line(to: NSPoint(x: 13.4, y: 10.3))
    rightEye.line(to: NSPoint(x: 13.0, y: 8.4))
    rightEye.line(to: NSPoint(x: 17.8, y: 10.0))
    rightEye.close()
    rightEye.fill()
}

// MARK: - 2. Casque Chanteuse (Round helmet + sweeping high ponytail + bold smiling ∩ ∩ arches)
private func drawSingerIcon() {
    // Flowing high ponytail sweeping up from crown & curving down the right side
    let pony = NSBezierPath()
    pony.move(to: NSPoint(x: 10.2, y: 17.6))
    pony.curve(to: NSPoint(x: 19.5, y: 20.6),
               controlPoint1: NSPoint(x: 11.8, y: 22.8),
               controlPoint2: NSPoint(x: 17.0, y: 23.4))
    pony.curve(to: NSPoint(x: 22.8, y: 4.8),
               controlPoint1: NSPoint(x: 23.0, y: 16.8),
               controlPoint2: NSPoint(x: 23.6, y: 9.8))
    pony.curve(to: NSPoint(x: 19.0, y: 2.2),
               controlPoint1: NSPoint(x: 22.0, y: 3.2),
               controlPoint2: NSPoint(x: 20.4, y: 2.2))
    pony.curve(to: NSPoint(x: 17.2, y: 14.5),
               controlPoint1: NSPoint(x: 19.8, y: 6.4),
               controlPoint2: NSPoint(x: 18.8, y: 11.5))
    pony.close()
    pony.fill()

    // Compact feminine spherical helmet with subtle chin
    let shell = NSBezierPath()
    shell.move(to: NSPoint(x: 7.4, y: 1.8))
    shell.line(to: NSPoint(x: 12.6, y: 1.8))
    shell.curve(to: NSPoint(x: 16.8, y: 10.2),
                controlPoint1: NSPoint(x: 15.8, y: 3.4),
                controlPoint2: NSPoint(x: 17.0, y: 6.6))
    shell.curve(to: NSPoint(x: 10.0, y: 18.2),
                controlPoint1: NSPoint(x: 16.6, y: 15.2),
                controlPoint2: NSPoint(x: 13.8, y: 18.2))
    shell.curve(to: NSPoint(x: 3.2, y: 10.2),
                controlPoint1: NSPoint(x: 6.2, y: 18.2),
                controlPoint2: NSPoint(x: 3.4, y: 15.2))
    shell.curve(to: NSPoint(x: 7.4, y: 1.8),
                controlPoint1: NSPoint(x: 3.0, y: 6.6),
                controlPoint2: NSPoint(x: 4.2, y: 3.4))
    shell.close()
    shell.fill()

    // Side headphone cups
    NSBezierPath(roundedRect: NSRect(x: 0.8, y: 6.6, width: 2.2, height: 6.4), xRadius: 1.1, yRadius: 1.1).fill()
    NSBezierPath(roundedRect: NSRect(x: 17.0, y: 6.6, width: 2.2, height: 6.4), xRadius: 1.1, yRadius: 1.1).fill()

    NSGraphicsContext.current?.compositingOperation = .destinationOut

    // Crisp separation notch between crown dome, right ear cup, and ponytail!
    let tieCut = NSBezierPath()
    tieCut.move(to: NSPoint(x: 11.2, y: 18.2))
    tieCut.curve(to: NSPoint(x: 18.8, y: 13.4),
                 controlPoint1: NSPoint(x: 14.4, y: 18.0),
                 controlPoint2: NSPoint(x: 17.4, y: 16.2))
    tieCut.lineWidth = 1.2
    tieCut.lineCapStyle = .round
    tieCut.stroke()

    let earSep = NSBezierPath()
    earSep.move(to: NSPoint(x: 19.6, y: 12.6))
    earSep.line(to: NSPoint(x: 19.6, y: 6.4))
    earSep.lineWidth = 1.05
    earSep.lineCapStyle = .round
    earSep.stroke()

    // Bold adorable smiling inverted-U eyes (∩ ∩)
    let leftArch = NSBezierPath()
    leftArch.move(to: NSPoint(x: 5.2, y: 8.0))
    leftArch.curve(to: NSPoint(x: 9.0, y: 8.0),
                   controlPoint1: NSPoint(x: 5.2, y: 12.2),
                   controlPoint2: NSPoint(x: 9.0, y: 12.2))
    leftArch.lineWidth = 1.85
    leftArch.lineCapStyle = .round
    leftArch.stroke()

    let rightArch = NSBezierPath()
    rightArch.move(to: NSPoint(x: 11.0, y: 8.0))
    rightArch.curve(to: NSPoint(x: 14.8, y: 8.0),
                    controlPoint1: NSPoint(x: 11.0, y: 12.2),
                    controlPoint2: NSPoint(x: 14.8, y: 12.2))
    rightArch.lineWidth = 1.85
    rightArch.lineCapStyle = .round
    rightArch.stroke()
}

// MARK: - 3. Poupou DJ (3 bold spiky anime hair flames + wide chibi visor + slanted DJ eyes)
private func drawPoupouIcon() {
    // Iconic 3 spiky glacier hair flames fanning up and slightly right!
    let hair = NSBezierPath()
    hair.move(to: NSPoint(x: 4.5, y: 12.2))
    // Left side spike
    hair.curve(to: NSPoint(x: 2.6, y: 19.6),
               controlPoint1: NSPoint(x: 2.8, y: 14.6),
               controlPoint2: NSPoint(x: 2.4, y: 17.6))
    hair.curve(to: NSPoint(x: 7.4, y: 17.4),
               controlPoint1: NSPoint(x: 4.6, y: 19.0),
               controlPoint2: NSPoint(x: 6.2, y: 18.2))
    // Hero center-top flame spike (tallest!)
    hair.curve(to: NSPoint(x: 13.4, y: 23.2),
               controlPoint1: NSPoint(x: 7.8, y: 20.8),
               controlPoint2: NSPoint(x: 10.6, y: 22.8))
    hair.curve(to: NSPoint(x: 15.6, y: 17.8),
               controlPoint1: NSPoint(x: 14.8, y: 21.2),
               controlPoint2: NSPoint(x: 15.4, y: 19.4))
    // Right flame spike
    hair.curve(to: NSPoint(x: 21.4, y: 20.0),
               controlPoint1: NSPoint(x: 17.8, y: 19.6),
               controlPoint2: NSPoint(x: 20.2, y: 20.4))
    hair.curve(to: NSPoint(x: 19.5, y: 12.2),
               controlPoint1: NSPoint(x: 21.4, y: 17.2),
               controlPoint2: NSPoint(x: 20.8, y: 14.4))
    hair.close()
    hair.fill()

    // Wide rounded horizontal chibi ski-goggle visor
    let visor = NSBezierPath()
    visor.move(to: NSPoint(x: 4.2, y: 11.4))
    visor.line(to: NSPoint(x: 19.8, y: 11.4))
    visor.curve(to: NSPoint(x: 18.8, y: 4.6),
                controlPoint1: NSPoint(x: 20.2, y: 8.6),
                controlPoint2: NSPoint(x: 19.8, y: 6.0))
    visor.curve(to: NSPoint(x: 12.0, y: 1.8),
                controlPoint1: NSPoint(x: 17.0, y: 2.6),
                controlPoint2: NSPoint(x: 14.6, y: 1.8))
    visor.curve(to: NSPoint(x: 5.2, y: 4.6),
                controlPoint1: NSPoint(x: 9.4, y: 1.8),
                controlPoint2: NSPoint(x: 7.0, y: 2.6))
    visor.curve(to: NSPoint(x: 4.2, y: 11.4),
                controlPoint1: NSPoint(x: 4.2, y: 6.0),
                controlPoint2: NSPoint(x: 3.8, y: 8.6))
    visor.close()
    visor.fill()

    // Chunky round side headphones
    NSBezierPath(roundedRect: NSRect(x: 1.0, y: 4.6, width: 2.6, height: 6.4), xRadius: 1.3, yRadius: 1.3).fill()
    NSBezierPath(roundedRect: NSRect(x: 20.4, y: 4.6, width: 2.6, height: 6.4), xRadius: 1.3, yRadius: 1.3).fill()

    NSGraphicsContext.current?.compositingOperation = .destinationOut

    // Clean horizontal forehead gap separating spiky hair from wide visor!
    let gap = NSBezierPath()
    gap.move(to: NSPoint(x: 3.6, y: 11.9))
    gap.line(to: NSPoint(x: 20.4, y: 11.9))
    gap.lineWidth = 1.25
    gap.stroke()

    // Bold slanted DJ wedge eyes inside the chibi visor
    let leftEye = NSBezierPath()
    leftEye.move(to: NSPoint(x: 5.8, y: 9.2))
    leftEye.line(to: NSPoint(x: 10.6, y: 7.0))
    leftEye.line(to: NSPoint(x: 11.0, y: 5.2))
    leftEye.line(to: NSPoint(x: 6.2, y: 6.8))
    leftEye.close()
    leftEye.fill()

    let rightEye = NSBezierPath()
    rightEye.move(to: NSPoint(x: 18.2, y: 9.2))
    rightEye.line(to: NSPoint(x: 13.4, y: 7.0))
    rightEye.line(to: NSPoint(x: 13.0, y: 5.2))
    rightEye.line(to: NSPoint(x: 17.8, y: 6.8))
    rightEye.close()
    rightEye.fill()
}

// MARK: - 4. Pop (Sweeping bangs + lush curved high ponytail + wide chibi visor + smiling crescent ⌒ ⌒ eyes)
private func drawPopIcon() {
    // Lush curved high ponytail swirling from top-right down behind right headphone!
    let pony = NSBezierPath()
    pony.move(to: NSPoint(x: 11.2, y: 18.0))
    pony.curve(to: NSPoint(x: 19.6, y: 21.0),
               controlPoint1: NSPoint(x: 12.8, y: 23.2),
               controlPoint2: NSPoint(x: 17.6, y: 23.6))
    pony.curve(to: NSPoint(x: 23.0, y: 5.4),
               controlPoint1: NSPoint(x: 22.8, y: 17.2),
               controlPoint2: NSPoint(x: 23.4, y: 10.2))
    pony.curve(to: NSPoint(x: 18.4, y: 1.6),
               controlPoint1: NSPoint(x: 22.4, y: 2.8),
               controlPoint2: NSPoint(x: 20.4, y: 1.6))
    pony.curve(to: NSPoint(x: 17.4, y: 12.0),
               controlPoint1: NSPoint(x: 19.4, y: 5.4),
               controlPoint2: NSPoint(x: 18.6, y: 9.0))
    pony.close()
    pony.fill()

    // Sweeping soft sculpted twin bangs crowning Pop's head (rounded anime curls, not pointy cat ears!)
    let bangs = NSBezierPath()
    bangs.move(to: NSPoint(x: 3.4, y: 12.0))
    bangs.curve(to: NSPoint(x: 8.0, y: 19.2),
                controlPoint1: NSPoint(x: 3.0, y: 16.6),
                controlPoint2: NSPoint(x: 5.2, y: 19.6))
    bangs.curve(to: NSPoint(x: 10.6, y: 15.6),
                controlPoint1: NSPoint(x: 9.4, y: 18.8),
                controlPoint2: NSPoint(x: 10.2, y: 17.2))
    bangs.curve(to: NSPoint(x: 15.4, y: 19.4),
                controlPoint1: NSPoint(x: 11.4, y: 18.2),
                controlPoint2: NSPoint(x: 13.4, y: 19.8))
    bangs.curve(to: NSPoint(x: 18.2, y: 12.0),
                controlPoint1: NSPoint(x: 17.8, y: 19.0),
                controlPoint2: NSPoint(x: 18.8, y: 15.6))
    bangs.close()
    bangs.fill()

    // Wide rounded horizontal chibi visor
    let visor = NSBezierPath()
    visor.move(to: NSPoint(x: 3.4, y: 11.0))
    visor.line(to: NSPoint(x: 17.8, y: 11.0))
    visor.curve(to: NSPoint(x: 16.8, y: 4.6),
                controlPoint1: NSPoint(x: 18.2, y: 8.2),
                controlPoint2: NSPoint(x: 17.8, y: 5.8))
    visor.curve(to: NSPoint(x: 10.6, y: 2.0),
                controlPoint1: NSPoint(x: 15.2, y: 2.8),
                controlPoint2: NSPoint(x: 13.0, y: 2.0))
    visor.curve(to: NSPoint(x: 4.4, y: 4.6),
                controlPoint1: NSPoint(x: 8.2, y: 2.0),
                controlPoint2: NSPoint(x: 6.0, y: 2.8))
    visor.curve(to: NSPoint(x: 3.4, y: 11.0),
                controlPoint1: NSPoint(x: 3.4, y: 5.8),
                controlPoint2: NSPoint(x: 3.0, y: 8.2))
    visor.close()
    visor.fill()

    // Chunky round headphones
    NSBezierPath(roundedRect: NSRect(x: 0.7, y: 4.6, width: 2.2, height: 6.0), xRadius: 1.1, yRadius: 1.1).fill()
    NSBezierPath(roundedRect: NSRect(x: 18.3, y: 4.6, width: 2.2, height: 6.0), xRadius: 1.1, yRadius: 1.1).fill()

    NSGraphicsContext.current?.compositingOperation = .destinationOut

    // Crisp forehead gap between sculpted bangs and wide chibi visor
    let gap = NSBezierPath()
    gap.move(to: NSPoint(x: 2.8, y: 11.6))
    gap.line(to: NSPoint(x: 18.4, y: 11.6))
    gap.lineWidth = 1.25
    gap.stroke()

    // Subtle notch separating bangs from right ponytail sweep
    let notch = NSBezierPath()
    notch.move(to: NSPoint(x: 17.6, y: 18.6))
    notch.curve(to: NSPoint(x: 19.6, y: 11.8),
                controlPoint1: NSPoint(x: 19.2, y: 16.4),
                controlPoint2: NSPoint(x: 19.8, y: 14.0))
    notch.lineWidth = 1.05
    notch.stroke()

    // Wide adorable smiling crescent eyes (⌒ ⌒)
    let leftArc = NSBezierPath()
    leftArc.move(to: NSPoint(x: 4.9, y: 6.2))
    leftArc.curve(to: NSPoint(x: 9.4, y: 6.2),
                  controlPoint1: NSPoint(x: 5.6, y: 9.6),
                  controlPoint2: NSPoint(x: 8.7, y: 9.6))
    leftArc.lineWidth = 1.75
    leftArc.lineCapStyle = .round
    leftArc.stroke()

    let rightArc = NSBezierPath()
    rightArc.move(to: NSPoint(x: 11.8, y: 6.2))
    rightArc.curve(to: NSPoint(x: 16.3, y: 6.2),
                   controlPoint1: NSPoint(x: 12.5, y: 9.6),
                   controlPoint2: NSPoint(x: 15.6, y: 9.6))
    rightArc.lineWidth = 1.75
    rightArc.lineCapStyle = .round
    rightArc.stroke()
}
