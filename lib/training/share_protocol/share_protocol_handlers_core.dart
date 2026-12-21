import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_fields.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';

class ShareProtocolOperatorReader {
  static Map<String, Object?> read(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode data,
  ) {
    return ShareFieldReader.read(ctx, element, data);
  }
}

class ShareProtocolTrainingResultReader {
  static Map<String, Object?> read(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode data,
  ) {
    return ShareFieldReader.read(ctx, element, data);
  }
}

class ShareProtocolTrainingConfigReader {
  static Map<String, Object?> read(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode data,
  ) {
    return ShareFieldReader.read(ctx, element, data);
  }
}

class ShareProtocolDifficultyReader {
  static Map<String, Object?> read(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode data,
  ) {
    return ShareFieldReader.read(ctx, element, data);
  }
}

class ShareProtocolChallengeReader {
  static Map<String, Object?> read(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode data,
  ) {
    return ShareFieldReader.read(ctx, element, data);
  }
}

class ShareProtocolVersusResultReader {
  static Map<String, Object?> read(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode data,
  ) {
    return ShareFieldReader.read(ctx, element, data);
  }
}

class ShareProtocolPresentationReader {
  static Map<String, Object?> read(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode data,
  ) {
    return ShareFieldReader.read(ctx, element, data);
  }
}
