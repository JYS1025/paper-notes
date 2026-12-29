import CoreGraphics
import Foundation
#if canImport(AppKit)
import AppKit
typealias PlatformFont = NSFont
public typealias PlatformColor = NSColor
func PlatformValue(_ p: CGPoint) -> NSValue { NSValue(point: p) }
func PlatformPath(_ points: [CGPoint]) -> NSBezierPath { let b = NSBezierPath(); for (k, p) in points.enumerated() { if k == 0 { b.move(to: p) } else { b.line(to: p) } }; return b }
#else
import UIKit
typealias PlatformFont = UIFont
public typealias PlatformColor = UIColor
func PlatformValue(_ p: CGPoint) -> NSValue { NSValue(cgPoint: p) }
func PlatformPath(_ points: [CGPoint]) -> UIBezierPath { let b = UIBezierPath(); for (k, p) in points.enumerated() { if k == 0 { b.move(to: p) } else { b.addLine(to: p) } }; return b }
#endif
extension PlatformColor {
  public convenience init(hex: String, alpha: CGFloat = 1) {
    let v = Int(hex.dropFirst(), radix: 16) ?? 0xFFE066, c = [16, 8, 0].map { CGFloat(v >> $0 & 255) / 255 }
    #if canImport(AppKit)
    self.init(srgbRed: c[0], green: c[1], blue: c[2], alpha: alpha)
    #else
    self.init(red: c[0], green: c[1], blue: c[2], alpha: alpha)
    #endif
  }
}
