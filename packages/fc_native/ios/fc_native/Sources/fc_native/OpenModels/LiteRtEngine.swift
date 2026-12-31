// The framework has no part for the simulator on an Intel Mac, and no simulator has the graphics chip.
#if canImport(CLiteRTLM) && !targetEnvironment(simulator)
  import CLiteRTLM
  import Foundation

  /// LiteRT-LM on the graphics chip, through its interface for C.
  final class LiteRtEngine: OpenEngine {
    private let engine: OpaquePointer

    init(_ model: OpenModel) throws {
      _ = litert_lm_set_min_log_level(kLiteRtLmLogSeverityError)
      var settings: OpaquePointer?
      try Self.check(
        litert_lm_engine_settings_create(
          model.path, "gpu", model.seesImages ? "gpu" : nil, nil, &settings))
      defer { litert_lm_engine_settings_delete(settings) }
      try Self.check(
        litert_lm_engine_settings_set_max_num_tokens(settings, Int32(model.contextWindow)))
      try Self.check(litert_lm_engine_settings_set_cache_dir(settings, model.cacheDirectory))
      try Self.check(litert_lm_engine_settings_enable_benchmark(settings))
      if model.looksAhead {
        var ahead: OpaquePointer?
        try Self.check(litert_lm_speculative_decoding_config_create(&ahead))
        defer { litert_lm_speculative_decoding_config_delete(ahead) }
        try Self.check(
          litert_lm_speculative_decoding_config_set_mode(
            ahead, kLiteRtLmSpeculativeDecodingModeOn))
        try Self.check(
          litert_lm_engine_settings_set_speculative_decoding_config(settings, ahead))
      }
      var engine: OpaquePointer?
      try Self.check(litert_lm_engine_create(settings, &engine))
      guard let engine else {
        throw BuiltInTrouble(failure: .failed, message: "LiteRT-LM made no engine")
      }
      self.engine = engine
    }

    deinit { litert_lm_engine_delete(engine) }

    func answer(
      _ talk: OpenTalk, stop: StopFlag, say: @escaping @Sendable (String) -> Void
    ) throws -> OpenAnswer {
      let conversation = try open(talk)
      defer { litert_lm_conversation_delete(conversation) }
      var options: OpaquePointer?
      try Self.check(litert_lm_conversation_optional_args_create(&options))
      defer { litert_lm_conversation_optional_args_delete(options) }
      if let limit = talk.maxOutputTokens {
        try Self.check(
          litert_lm_conversation_optional_args_set_max_output_tokens(options, Int32(limit)))
      }
      let listener = Listener(conversation, stop: stop, say: say)
      try Self.check(
        litert_lm_conversation_send_message_stream(
          conversation, talk.message, nil, options, hear,
          Unmanaged.passUnretained(listener).toOpaque()))
      // The callback runs on a thread of the library until the last piece, and nothing may be
      // deleted before that.
      withExtendedLifetime(listener) {
        listener.done.wait()
        _ = litert_lm_conversation_wait_until_done(conversation)
      }
      if let trouble = listener.trouble { throw trouble }
      var answer = OpenAnswer()
      answer.calls = listener.calls
      answer.first = listener.first
      try? measure(conversation, &answer)
      let limit = talk.maxOutputTokens ?? .max
      answer.isCut = listener.isFull || answer.outputTokens >= limit
      return answer
    }

    private func open(_ talk: OpenTalk) throws -> OpaquePointer {
      var sampler: OpaquePointer?
      try Self.check(litert_lm_sampler_params_create(kLiteRtLmSamplerTypeTopP, &sampler))
      defer { litert_lm_sampler_params_delete(sampler) }
      try Self.check(litert_lm_sampler_params_set_top_k(sampler, Int32(talk.topK)))
      try Self.check(litert_lm_sampler_params_set_top_p(sampler, Float(talk.topP)))
      try Self.check(litert_lm_sampler_params_set_temperature(sampler, Float(talk.temperature)))
      try Self.check(litert_lm_sampler_params_set_seed(sampler, Int32.random(in: 1...Int32.max)))
      var session: OpaquePointer?
      try Self.check(litert_lm_session_config_create(&session))
      defer { litert_lm_session_config_delete(session) }
      try Self.check(litert_lm_session_config_set_sampler_params(session, sampler))
      var thinking: OpaquePointer?
      try Self.check(litert_lm_thinking_config_create(&thinking))
      defer { litert_lm_thinking_config_delete(thinking) }
      // It would fill half of the window, and does not make the use of tools better.
      try Self.check(litert_lm_thinking_config_set_enable_thinking(thinking, false))
      var config: OpaquePointer?
      try Self.check(litert_lm_conversation_config_create(&config))
      defer { litert_lm_conversation_config_delete(config) }
      try Self.check(litert_lm_conversation_config_set_session_config(config, session))
      try Self.check(litert_lm_conversation_config_set_thinking_config(config, thinking))
      try Self.check(litert_lm_conversation_config_set_messages(config, talk.history))
      try Self.check(litert_lm_conversation_config_set_tools(config, talk.tools))
      var conversation: OpaquePointer?
      try Self.check(litert_lm_conversation_create(engine, config, &conversation))
      guard let conversation else {
        throw BuiltInTrouble(failure: .failed, message: "LiteRT-LM made no conversation")
      }
      return conversation
    }

    private func measure(_ conversation: OpaquePointer, _ answer: inout OpenAnswer) throws {
      var found: OpaquePointer?
      try Self.check(litert_lm_conversation_get_benchmark_info(conversation, &found))
      defer { litert_lm_benchmark_info_delete(found) }
      var turns = 0
      try Self.check(litert_lm_benchmark_info_get_num_prefill_turns(found, &turns))
      for turn in 0..<turns {
        var count = 0
        try Self.check(litert_lm_benchmark_info_get_prefill_token_count_at(found, turn, &count))
        answer.inputTokens += count
        try Self.check(
          litert_lm_benchmark_info_get_prefill_tokens_per_sec_at(
            found, turn, &answer.readPerSecond))
      }
      try Self.check(litert_lm_benchmark_info_get_num_decode_turns(found, &turns))
      for turn in 0..<turns {
        var count = 0
        try Self.check(litert_lm_benchmark_info_get_decode_token_count_at(found, turn, &count))
        answer.outputTokens += count
        try Self.check(
          litert_lm_benchmark_info_get_decode_tokens_per_sec_at(
            found, turn, &answer.writtenPerSecond))
      }
    }

    private static func check(_ status: LiteRtLmStatusCode) throws {
      guard status != kLiteRtLmStatusOk else { return }
      let message = litert_lm_get_last_error_message().map { String(cString: $0) }
      throw trouble(status, message ?? "")
    }

    fileprivate static func trouble(_ status: LiteRtLmStatusCode, _ message: String)
      -> BuiltInTrouble
    {
      // The memory of the phone can be exhausted as well.
      let isTooLong =
        message.contains("ContextLimitReached") || message.contains("maximum number of tokens")
      return BuiltInTrouble(
        failure: isTooLong ? .tooLong : .failed,
        message: "LiteRT-LM \(status.rawValue): \(message.prefix(300))")
    }
  }

  /// What comes of one answer. Written on the thread of the library, and read after `done`.
  private final class Listener {
    let done = DispatchSemaphore(value: 0)
    private(set) var calls: [BuiltInCall] = []
    private(set) var trouble: BuiltInTrouble?
    private(set) var first: TimeInterval = 0

    /// The window was full before the answer ended.
    private(set) var isFull = false

    private let conversation: OpaquePointer
    private let stop: StopFlag
    private let say: (String) -> Void
    private let start = ProcessInfo.processInfo.systemUptime

    init(_ conversation: OpaquePointer, stop: StopFlag, say: @escaping (String) -> Void) {
      self.conversation = conversation
      self.stop = stop
      self.say = say
    }

    func hear(_ chunk: OpaquePointer?) {
      var isFinal = false
      _ = litert_lm_stream_chunk_is_final(chunk, &isFinal)
      if first == 0 { first = ProcessInfo.processInfo.systemUptime - start }
      var text: UnsafePointer<CChar>?
      if litert_lm_stream_chunk_get_text(chunk, &text) == kLiteRtLmStatusOk, let text {
        let piece = OpenPiece(String(cString: text))
        calls += piece.calls
        if !piece.text.isEmpty { say(piece.text) }
      }
      guard isFinal else {
        // The one function that may be called from here, and only now.
        if stop.isRaised { _ = litert_lm_conversation_cancel_process(conversation) }
        return
      }
      var error: UnsafePointer<CChar>?
      if litert_lm_stream_chunk_get_error(chunk, &error) == kLiteRtLmStatusOk, let error {
        var status = kLiteRtLmStatusUnknown
        _ = litert_lm_stream_chunk_get_status_code(chunk, &status)
        trouble = LiteRtEngine.trouble(status, String(cString: error))
      }
      var reason: UnsafePointer<CChar>?
      if litert_lm_stream_chunk_get_finish_reason(chunk, &reason) == kLiteRtLmStatusOk, let reason {
        isFull = String(cString: reason) == "max_tokens"
      }
      done.signal()
    }
  }

  private func hear(_ listener: UnsafeMutableRawPointer?, _ chunk: OpaquePointer?) {
    guard let listener else { return }
    Unmanaged<Listener>.fromOpaque(listener).takeUnretainedValue().hear(chunk)
  }
#endif
