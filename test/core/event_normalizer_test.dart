import 'package:beforeyougo_voice/voice/src/core/event_normalizer.dart';
import 'package:beforeyougo_voice/voice/src/core/realtime_events.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('current event names', () {
    test('maps a user transcription delta', () {
      final event = RealtimeEventNormalizer.normalize(<String, dynamic>{
        'type': 'conversation.item.input_audio_transcription.delta',
        'item_id': 'item_1',
        'delta': 'I am heading to',
      });

      expect(event, isA<UserTranscriptDelta>());
      final delta = event as UserTranscriptDelta;
      expect(delta.itemId, 'item_1');
      expect(delta.delta, 'I am heading to');
    });

    test('maps a completed user transcription', () {
      final event = RealtimeEventNormalizer.normalize(<String, dynamic>{
        'type': 'conversation.item.input_audio_transcription.completed',
        'item_id': 'item_1',
        'transcript': 'I am heading to the desert for two nights.',
      });

      expect(event, isA<UserTranscriptCompleted>());
      expect(
        (event as UserTranscriptCompleted).transcript,
        'I am heading to the desert for two nights.',
      );
    });

    test('maps an assistant transcript delta', () {
      final event = RealtimeEventNormalizer.normalize(<String, dynamic>{
        'type': 'response.output_audio_transcript.delta',
        'item_id': 'item_2',
        'delta': 'Pack a sleeping bag',
      });

      expect(event, isA<AssistantTranscriptDelta>());
      expect((event as AssistantTranscriptDelta).itemId, 'item_2');
    });

    test('maps a finished assistant transcript', () {
      final event = RealtimeEventNormalizer.normalize(<String, dynamic>{
        'type': 'response.output_audio_transcript.done',
        'item_id': 'item_2',
        'transcript': 'Pack a sleeping bag and plenty of water.',
      });

      expect(event, isA<AssistantTranscriptCompleted>());
    });

    test('maps VAD and response lifecycle events', () {
      expect(
        RealtimeEventNormalizer.normalize(
            <String, dynamic>{'type': 'input_audio_buffer.speech_started'}),
        isA<SpeechStarted>(),
      );
      expect(
        RealtimeEventNormalizer.normalize(
            <String, dynamic>{'type': 'input_audio_buffer.speech_stopped'}),
        isA<SpeechStopped>(),
      );
      expect(
        RealtimeEventNormalizer.normalize(<String, dynamic>{'type': 'response.created'}),
        isA<ResponseStarted>(),
      );
      expect(
        RealtimeEventNormalizer.normalize(<String, dynamic>{'type': 'response.done'}),
        isA<ResponseCompleted>(),
      );
      expect(
        RealtimeEventNormalizer.normalize(<String, dynamic>{'type': 'session.created'}),
        isA<SessionReady>(),
      );
    });

    test('extracts error details', () {
      final event = RealtimeEventNormalizer.normalize(<String, dynamic>{
        'type': 'error',
        'error': <String, dynamic>{
          'message': 'Your session has expired.',
          'code': 'session_expired',
        },
      });

      expect(event, isA<RealtimeErrorEvent>());
      final error = event as RealtimeErrorEvent;
      expect(error.message, 'Your session has expired.');
      expect(error.code, 'session_expired');
    });
  });

  group('rename tolerance', () {
    test('accepts the older assistant transcript names', () {
      expect(
        RealtimeEventNormalizer.normalize(<String, dynamic>{
          'type': 'response.audio_transcript.delta',
          'item_id': 'a',
          'delta': 'hi',
        }),
        isA<AssistantTranscriptDelta>(),
      );
      expect(
        RealtimeEventNormalizer.normalize(<String, dynamic>{
          'type': 'response.audio_transcript.done',
          'item_id': 'a',
          'transcript': 'hi',
        }),
        isA<AssistantTranscriptCompleted>(),
      );
    });

    test('an unknown assistant transcript name still routes by shape', () {
      final event = RealtimeEventNormalizer.normalize(<String, dynamic>{
        'type': 'response.v9.output_audio_transcript.delta',
        'item_id': 'a',
        'delta': 'future proof',
      });

      expect(event, isA<AssistantTranscriptDelta>());
      expect((event as AssistantTranscriptDelta).delta, 'future proof');
    });

    test('user transcription wins over the assistant branch', () {
      // 'input_audio_transcription' contains 'audio_transcript' as a substring.
      // If the fallbacks were ordered the other way, this user line would be
      // attributed to the assistant and the chat would show the wrong speaker.
      final event = RealtimeEventNormalizer.normalize(<String, dynamic>{
        'type': 'conversation.item.v9.input_audio_transcription.delta',
        'item_id': 'u1',
        'delta': 'mine',
      });

      expect(event, isA<UserTranscriptDelta>());
    });
  });

  group('resilience', () {
    test('an unknown event is kept rather than dropped', () {
      final event = RealtimeEventNormalizer.normalize(
          <String, dynamic>{'type': 'rate_limits.updated'});

      expect(event, isA<UnhandledEvent>());
      expect(event.rawType, 'rate_limits.updated');
    });

    test('a payload with no type does not throw', () {
      expect(
        RealtimeEventNormalizer.normalize(const <String, dynamic>{}),
        isA<UnhandledEvent>(),
      );
    });

    test('falls back to a nested item id', () {
      final event = RealtimeEventNormalizer.normalize(<String, dynamic>{
        'type': 'response.output_audio_transcript.delta',
        'item': <String, dynamic>{'id': 'nested_1'},
        'delta': 'x',
      });

      expect((event as AssistantTranscriptDelta).itemId, 'nested_1');
    });

    test('text still lands when the field is named differently', () {
      final event = RealtimeEventNormalizer.normalize(<String, dynamic>{
        'type': 'conversation.item.input_audio_transcription.completed',
        'item_id': 'u2',
        'text': 'fallback wording',
      });

      expect((event as UserTranscriptCompleted).transcript, 'fallback wording');
    });
  });
}
