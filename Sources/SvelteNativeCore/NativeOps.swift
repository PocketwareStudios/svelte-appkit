import Foundation

/// What a platform's view layer implements: one native view per node id, updated by the batches
/// of operations js/src/renderer.ts sends through `__native.apply(ops)`.
///
/// Elements: `root` (id 0, the screen), `box` (a stack), `text`, `button`, `input`, and `label`
/// (bare text inside a box). See the README for their attributes.
public protocol NativeTree: AnyObject {
	func create(_ id: Int, kind: String)
	func setAttribute(_ id: Int, _ name: String, _ value: AttributeValue)
	func setText(_ id: Int, _ text: String)
	func setChildren(_ id: Int, _ children: [Int])
	func release(_ id: Int)
	/// The view tree as indented text: `<kind> [x,y w×h] "text"` per line (used by the self-test).
	func describe() -> String
	/// Draws every attribute of a NativeStyle (packages/svelte-appkit/src/style.d.ts). When false, the
	/// renderer sends only the layout and text size that all view layers know.
	var supportsStyles: Bool { get }
}

extension NativeTree {
	public var supportsStyles: Bool { false }
}

extension NativeTree {
	/// Applies one batch from JS: `[op, id, ...args]` arrays.
	public func apply(_ ops: [[Any]]) {
		for op in ops {
			guard let name = op.first as? String, op.count >= 2,
				  let id = (op[1] as? NSNumber)?.intValue else { continue }
			switch name {
			case "create": create(id, kind: op[2] as? String ?? "box")
			case "attr": setAttribute(id, op[2] as? String ?? "", AttributeValue(op.count > 3 ? op[3] : nil))
			case "text": setText(id, op[2] as? String ?? "")
			case "children": setChildren(id, (op[2] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue })
			case "release": release(id)
			default: NSLog("svelte-native: unknown op \(name)")
			}
		}
	}
}

/// An attribute value from JS (`null`/`undefined` when removed), with the conversions the view
/// layers need.
public struct AttributeValue {
	public let raw: Any?

	init(_ raw: Any?) {
		self.raw = raw is NSNull ? nil : raw
	}

	public var isRemoved: Bool { raw == nil }
	/// Present and not `false` (a bare attribute like `grow` arrives as `true` or `""`).
	public var isOn: Bool { raw != nil && (raw as? Bool) != false }
	public var number: Double? { (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap(Double.init) }
	public var string: String? { raw.map { "\($0)" } }
}

/// A color attribute's parts: `light-dark(#…, #…)` gives both, any other value the same one twice.
public func splitLightDark(_ value: String) -> (light: String, dark: String) {
	guard value.hasPrefix("light-dark("), value.hasSuffix(")") else { return (value, value) }
	let parts = value.dropFirst("light-dark(".count).dropLast().split(separator: ",")
		.map { $0.trimmingCharacters(in: .whitespaces) }
	return parts.count == 2 ? (parts[0], parts[1]) : (value, value)
}

/// sRGB components of `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa`, each 0–1.
public func parseHexColor(_ value: String) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
	var hex = value.trimmingCharacters(in: .whitespaces)
	guard hex.hasPrefix("#") else { return nil }
	hex.removeFirst()
	if hex.count == 3 || hex.count == 4 { hex = hex.map { "\($0)\($0)" }.joined() }
	guard hex.count == 6 || hex.count == 8, let rgba = UInt64(hex, radix: 16) else { return nil }
	let v = hex.count == 8 ? rgba : rgba << 8 | 0xff
	return (Double((v >> 24) & 0xff) / 255, Double((v >> 16) & 0xff) / 255,
			Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
}
