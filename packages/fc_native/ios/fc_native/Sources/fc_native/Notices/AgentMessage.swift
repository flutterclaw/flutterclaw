import Intents

/// Messages between the user and an agent, in the words of the system. They never carry the text:
/// the system keeps what it is told here.
enum AgentMessage {
  /// From an agent. The user is the recipient, which the system adds by itself.
  static func incoming(
    from agent: NoticeAgent, conversationId: String
  ) -> INSendMessageIntent {
    INSendMessageIntent(
      recipients: nil,
      outgoingMessageType: .outgoingMessageText,
      content: nil,
      speakableGroupName: nil,
      conversationIdentifier: conversationId,
      serviceName: nil,
      sender: person(id: agent.id, name: agent.name, orb: agent.orbColors?.map(UInt32.init(argb:))),
      attachments: nil
    )
  }

  static func outgoing(to agent: Directory.Agent) -> INSendMessageIntent {
    INSendMessageIntent(
      recipients: [person(id: agent.id, name: agent.name, orb: agent.orb)],
      outgoingMessageType: .outgoingMessageText,
      content: nil,
      speakableGroupName: nil,
      conversationIdentifier: agent.id,
      serviceName: nil,
      sender: nil,
      attachments: nil
    )
  }

  /// The agent of a message that the system gives back. It turns an incoming one around when it
  /// suggests to answer.
  static func agentId(in intent: INSendMessageIntent) -> String? {
    (intent.recipients?.first ?? intent.sender)?.customIdentifier
  }

  private static func person(id: String, name: String, orb: [UInt32]?) -> INPerson {
    INPerson(
      personHandle: INPersonHandle(value: id, type: .unknown),
      nameComponents: nil,
      displayName: name,
      image: orb.flatMap(OrbPicture.png).map { INImage(imageData: $0) },
      contactIdentifier: nil,
      customIdentifier: id
    )
  }
}
