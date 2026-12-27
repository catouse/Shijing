// Build in this directory with swift Icon.swift && iconutil -c icns AppIcon.iconset -o AppIcon.icns
import AppKit
import CoreGraphics
import Foundation

// All dimensions are in a 1024-point square, y increasing downward.
func color(_ rgb: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: a)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x,y: y) }

func squircle() -> CGPath {
    let p = CGMutablePath()
    // Two cubic Beziers per corner provide continuous entry into the flat sides.
    let center = point(512,512)
    p.move(to: point(512,100))
    for i in 0..<4 {
        let t = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: CGFloat(i) * .pi/2).translatedBy(x:-center.x, y:-center.y)
        p.addLine(to: point(641,100).applying(t))
        p.addCurve(to: point(862,162).applying(t), control1: point(757,100).applying(t), control2: point(816,115).applying(t))
        p.addCurve(to: point(924,383).applying(t), control1: point(909,208).applying(t), control2: point(924,267).applying(t))
    }
    p.closeSubpath()
    return p
}

func polygon(_ pts:[CGPoint], radius:[CGFloat]) -> CGPath {
    let p = CGMutablePath()
    let n = pts.count
    p.move(to:point((pts.last!.x+pts[0].x)/2, (pts.last!.y+pts[0].y)/2))
    for i in 0..<n { p.addArc(tangent1End: pts[i], tangent2End: pts[(i+1)%n], radius: radius[i]) }
    p.closeSubpath()
    return p
}

func icon(size: Int) -> CGImage {
    let c = CGContext(data: nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(size)/1024
    c.translateBy(x: 0,y: CGFloat(size)); c.scaleBy(x: s,y: -s)
    c.setShouldAntialias(true)
    func fill(_ path: CGPath, _ col: CGColor) {
        c.addPath(path); c.setFillColor(col); c.fillPath(using: .evenOdd)
    }
    func stroke(_ path: CGPath, _ w: CGFloat, _ col: CGColor) {
        c.addPath(path); c.setLineWidth(w); c.setStrokeColor(col); c.strokePath()
    }
    func gradient(_ path: CGPath, _ colors:[CGColor], _ start:CGPoint, _ end:CGPoint) {
        c.saveGState()
        c.addPath(path); c.clip(using: .evenOdd)
        c.drawLinearGradient(CGGradient(colorsSpace:space,colors:colors as CFArray,locations:nil)!,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        c.restoreGState()
    }
    let base = squircle()
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0,height: -13*s),blur: 18*s,color: color(0,0.32))
    fill(base,color(0x101215))
    c.restoreGState()
    gradient(base,[color(0x34383B),color(0x1C2023),color(0x101215)],point(414,100),point(610,924))
    c.saveGState()
    c.addPath(base); c.clip()
    stroke(base,7,color(0xFFFFFF,0.14))
    c.restoreGState()
    stroke(base,1.7,color(0x000000,0.26))

    let left = CGMutablePath()
    let right = CGMutablePath()
    left.addPath(polygon([point(220,316),point(577,316),point(443,750),point(220,750)],radius:[68,21,24,68]))
    right.addPath(polygon([point(629,274),point(804,274),point(804,708),point(493,708)],radius:[24,68,68,21]))
    let count = size <= 32 ? 3 : 4
    let hole: CGFloat = size < 32 ? 66 : 52
    for i in 0..<count {
        let offset = CGFloat(i)*270/CGFloat(count-1)
        left.addRoundedRect(in:CGRect(x:286-hole/2,y:400-hole/2+offset,width:hole,height:hole-6),cornerWidth:12,cornerHeight:12)
        right.addRoundedRect(in:CGRect(x:738-hole/2,y:358-hole/2+offset,width:hole,height:hole-6),cornerWidth:12,cornerHeight:12)
    }
    let triangle = polygon([point(405,356),point(687,512),point(405,668)],radius:[24,24,24])
    let a = left.subtracting(triangle,using:.evenOdd)
    let b = right.subtracting(triangle,using:.evenOdd)
    for (idx,part) in [a,b].enumerated() {
        c.saveGState(); c.setShadow(offset: CGSize(width:0,height:-10*s),blur:14*s,color:color(0,0.33))
        fill(part,color(0xDDFF7E)); c.restoreGState()
        gradient(part,idx==0 ? [color(0xEDFFA4),color(0xD6FA69),color(0xBAE449)] : [color(0xDFFA88),color(0xD6FA69),color(0xB1DB39)],point(448,274),point(552,750))
        stroke(part,1.7,color(0xFFFFFF,0.23))
    }
    return c.makeImage()!
}

func write(_ image:CGImage,to path:String) throws {
    try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path))
}

let dir = "AppIcon.iconset"
try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for factor in [1,2] {
        let scale = factor == 2 ? "@2x" : ""
        let image = icon(size:size*factor)
        try write(image,to:"\(dir)/icon_\(size)x\(size)\(scale).png")
        if size == 512 && factor == 2 {try write(image,to:"AppIcon.png")}
    }
}
