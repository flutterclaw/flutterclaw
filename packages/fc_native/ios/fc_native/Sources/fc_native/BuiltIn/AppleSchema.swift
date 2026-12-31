#if canImport(FoundationModels)
  import Foundation
  import FoundationModels

  /// Turns the JSON schema of a tool into the one of Apple, which knows less. What is lost is only a
  /// hint: the runtime checks the arguments of every call.
  @available(iOS 26.0, *)
  enum AppleSchema {
    static func of(_ tool: BuiltInTool) throws -> GenerationSchema {
      let json = try JSONSerialization.jsonObject(with: Data(tool.parametersJson.utf8))
      return try GenerationSchema(
        root: object(json as? [String: Any] ?? [:], name: tool.name), dependencies: [])
    }

    /// `name` has to be another one for every type of one schema.
    private static func object(_ json: [String: Any], name: String) -> DynamicGenerationSchema {
      let required = Set(json["required"] as? [String] ?? [])
      let properties = json["properties"] as? [String: Any] ?? [:]
      return DynamicGenerationSchema(
        name: name,
        description: json["description"] as? String,
        // A dictionary has no order, and the model writes the properties in the one they have here.
        properties: properties.keys
          .sorted { (required.contains($0) ? 0 : 1, $0) < (required.contains($1) ? 0 : 1, $1) }
          .map { key in
            let property = properties[key] as? [String: Any] ?? [:]
            return DynamicGenerationSchema.Property(
              name: key,
              description: property["description"] as? String,
              schema: value(property, name: "\(name)_\(key)"),
              isOptional: !required.contains(key))
          })
    }

    private static func value(_ json: [String: Any], name: String) -> DynamicGenerationSchema {
      if let words = json["enum"] as? [String], !words.isEmpty {
        return DynamicGenerationSchema(name: name, anyOf: words)
      }
      switch type(json) {
      case "object": return object(json, name: name)
      case "array":
        return DynamicGenerationSchema(
          arrayOf: value(json["items"] as? [String: Any] ?? [:], name: "\(name)_item"))
      case "integer": return DynamicGenerationSchema(type: Int.self)
      case "number": return DynamicGenerationSchema(type: Double.self)
      case "boolean": return DynamicGenerationSchema(type: Bool.self)
      default: return DynamicGenerationSchema(type: String.self)
      }
    }

    /// The first one that is not null, when there are several.
    private static func type(_ json: [String: Any]) -> String? {
      if let name = json["type"] as? String { return name }
      if let names = json["type"] as? [String] { return names.first { $0 != "null" } }
      return json["properties"] == nil ? nil : "object"
    }
  }
#endif
