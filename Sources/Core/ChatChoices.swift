import Foundation

// Only the menu uses this projection. Never walk older logs to populate it.
package struct ChatChoices {
  package let visible, more: [Record]

  package init(_ recent: [Record], current: String?, running: [URL: RunningChat],
    quiet: Set<URL>, waiting: Waiting) {
    var priority = [Record](), pending = [Record](), idle = [Record]()
    for chat in recent {
      if chat.id == current || running[chat.url] != nil { priority.append(chat) }
      else if quiet.contains(chat.url) { pending.append(chat) }
      else { idle.append(chat) }
    }
    let rest = pending + idle
    let slots = max(0, 6 - priority.count)
    visible = priority + rest.prefix(slots)
    switch waiting {
    case .unconfirmed, .identifying, .lostPin, .unavailable:
      more = Array(rest.dropFirst(slots))
    default:
      more = []
    }
  }
}
