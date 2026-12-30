import Foundation
import CryptoKit

struct LocalProfile: Codable {
  let id: String
  var username: String
  let createdAt: String
}

private struct StoredProfiles: Codable {
  var activeId: String?
  var profiles: [LocalProfile]
}

// Local player profiles, ported from the Android wrapper and lib/profiles.js.
// They are display names for the game's browser-side login check, not Websim
// accounts, and have no passwords.
final class ProfileStore {
  static let maxProfiles = 8
  private let defaultsKey = "retroblox_ios_profiles_v1"
  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  static func cleanName(_ raw: String?) -> (ok: Bool, name: String?, error: String?) {
    guard let raw = raw else { return (false, nil, "Enter a player name.") }
    var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while name.hasPrefix("@") { name.removeFirst() }
    if name.isEmpty { return (false, nil, "Enter a player name.") }
    if name.count < 3 { return (false, nil, "Use at least 3 letters or numbers.") }
    if name.count > 20 { return (false, nil, "Use 20 characters or fewer.") }
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_")
    if name.unicodeScalars.contains(where: { !allowed.contains($0) }) {
      return (false, nil, "Use only letters, numbers, and _ (no spaces).")
    }
    return (true, name, nil)
  }

  static func profileId(_ name: String) -> String {
    let digest = SHA256.hash(data: Data(name.lowercased().utf8))
    return "local-" + digest.prefix(6).map { String(format: "%02x", $0) }.joined()
  }

  static func jsonString(_ object: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: []),
          let text = String(data: data, encoding: .utf8) else { return "{}" }
    return text
  }

  private static func resultJSON(ok: Bool, profile: LocalProfile? = nil, error: String? = nil) -> String {
    var object: [String: Any] = ["ok": ok]
    if ok, let profile = profile {
      object["profile"] = ["id": profile.id, "username": profile.username]
    } else {
      object["error"] = error ?? "Could not sign in. Try again."
    }
    return jsonString(object)
  }

  static func isOk(_ json: String) -> Bool {
    guard let data = json.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
    return (object["ok"] as? Bool) == true
  }

  private static let timestampFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()

  private static func now() -> String {
    timestampFormatter.string(from: Date())
  }

  private func load() -> StoredProfiles {
    guard let data = defaults.data(forKey: defaultsKey),
          let root = try? JSONDecoder().decode(StoredProfiles.self, from: data) else {
      return StoredProfiles(activeId: nil, profiles: [])
    }
    var profiles: [LocalProfile] = []
    for item in root.profiles {
      if profiles.count >= ProfileStore.maxProfiles { break }
      let cleaned = ProfileStore.cleanName(item.username)
      guard cleaned.ok, let username = cleaned.name else { continue }
      if profiles.contains(where: { $0.id == item.id }) { continue }
      profiles.append(LocalProfile(id: item.id, username: username, createdAt: item.createdAt))
    }
    var activeId: String?
    if let id = root.activeId, profiles.contains(where: { $0.id == id }) { activeId = id }
    return StoredProfiles(activeId: activeId, profiles: profiles)
  }

  private func save(_ data: StoredProfiles) {
    if let encoded = try? JSONEncoder().encode(data) {
      defaults.set(encoded, forKey: defaultsKey)
    }
  }

  func activeProfile() -> LocalProfile? {
    let data = load()
    guard let id = data.activeId else { return nil }
    return data.profiles.first(where: { $0.id == id })
  }

  func stateJSON() -> String {
    let data = load()
    let profiles: [[String: String]] = data.profiles.map { ["id": $0.id, "username": $0.username] }
    let object: [String: Any] = ["activeId": data.activeId ?? NSNull(), "profiles": profiles]
    return ProfileStore.jsonString(object)
  }

  func signIn(_ rawName: String?) -> String {
    let cleaned = ProfileStore.cleanName(rawName)
    guard cleaned.ok, let name = cleaned.name else {
      return ProfileStore.resultJSON(ok: false, error: cleaned.error)
    }
    var data = load()
    let lower = name.lowercased()
    var profile: LocalProfile
    if let found = data.profiles.first(where: { $0.username.lowercased() == lower || $0.id == ProfileStore.profileId(name) }) {
      if let index = data.profiles.firstIndex(where: { $0.id == found.id }) {
        data.profiles[index].username = name
        profile = data.profiles[index]
      } else {
        profile = found
      }
    } else {
      if data.profiles.count >= ProfileStore.maxProfiles {
        return ProfileStore.resultJSON(ok: false, error: "This device already has \(ProfileStore.maxProfiles) players. Pick one below.")
      }
      var id = ProfileStore.profileId(name)
      while data.profiles.contains(where: { $0.id == id }) { id += "x" }
      profile = LocalProfile(id: id, username: name, createdAt: ProfileStore.now())
      data.profiles.append(profile)
    }
    data.activeId = profile.id
    save(data)
    return ProfileStore.resultJSON(ok: true, profile: profile)
  }

  func choose(_ id: String?) -> String {
    guard let id = id, !id.isEmpty else {
      return ProfileStore.resultJSON(ok: false, error: "Pick a saved player.")
    }
    var data = load()
    guard let profile = data.profiles.first(where: { $0.id == id }) else {
      return ProfileStore.resultJSON(ok: false, error: "That player is not saved on this device.")
    }
    data.activeId = profile.id
    save(data)
    return ProfileStore.resultJSON(ok: true, profile: profile)
  }
}
