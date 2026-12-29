import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'proto_reader.dart';
import 'proto_writer.dart';

/// One of the three messages that begin a connection.
@immutable
final class HandshakeMessage {
  const HandshakeMessage({
    this.clientHello,
    this.serverHello,
    this.clientFinish,
  });

  factory HandshakeMessage.read(ProtoReader reader) {
    ClientHello? clientHello;
    ServerHello? serverHello;
    ClientFinish? clientFinish;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 2:
          clientHello = ClientHello.read(reader.message());
        case 3:
          serverHello = ServerHello.read(reader.message());
        case 4:
          clientFinish = ClientFinish.read(reader.message());
      }
    }
    return HandshakeMessage(
      clientHello: clientHello,
      serverHello: serverHello,
      clientFinish: clientFinish,
    );
  }

  final ClientHello? clientHello;
  final ServerHello? serverHello;
  final ClientFinish? clientFinish;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(2, clientHello?.toBytes())
            ..bytes(3, serverHello?.toBytes())
            ..bytes(4, clientFinish?.toBytes()))
          .toBytes();
}

@immutable
final class ClientHello {
  const ClientHello({required this.ephemeral});

  factory ClientHello.read(ProtoReader reader) {
    var ephemeral = Uint8List(0);
    while (reader.moveNext()) {
      if (reader.field == 1) ephemeral = reader.bytes();
    }
    return ClientHello(ephemeral: ephemeral);
  }

  final Uint8List ephemeral;

  Uint8List toBytes() => (ProtoWriter()..bytes(1, ephemeral)).toBytes();
}

@immutable
final class ServerHello {
  const ServerHello({
    required this.ephemeral,
    required this.encryptedStatic,
    required this.payload,
  });

  /// What is missing is empty, and fails where it is decrypted.
  factory ServerHello.read(ProtoReader reader) {
    var ephemeral = Uint8List(0);
    var encryptedStatic = Uint8List(0);
    var payload = Uint8List(0);
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          ephemeral = reader.bytes();
        case 2:
          encryptedStatic = reader.bytes();
        case 3:
          payload = reader.bytes();
      }
    }
    return ServerHello(
      ephemeral: ephemeral,
      encryptedStatic: encryptedStatic,
      payload: payload,
    );
  }

  final Uint8List ephemeral;
  final Uint8List encryptedStatic;

  /// The certificates of the server, encrypted.
  final Uint8List payload;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, ephemeral)
            ..bytes(2, encryptedStatic)
            ..bytes(3, payload))
          .toBytes();
}

@immutable
final class ClientFinish {
  const ClientFinish({required this.encryptedStatic, required this.payload});

  factory ClientFinish.read(ProtoReader reader) {
    var encryptedStatic = Uint8List(0);
    var payload = Uint8List(0);
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          encryptedStatic = reader.bytes();
        case 2:
          payload = reader.bytes();
      }
    }
    return ClientFinish(encryptedStatic: encryptedStatic, payload: payload);
  }

  final Uint8List encryptedStatic;

  /// The `ClientPayload`, encrypted.
  final Uint8List payload;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, encryptedStatic)
            ..bytes(2, payload))
          .toBytes();
}

/// What proves that a server belongs to WhatsApp: the key of the root signs the
/// intermediate certificate, whose key signs the one of the server.
@immutable
final class CertificateChain {
  const CertificateChain({this.leaf, this.intermediate});

  factory CertificateChain.read(ProtoReader reader) {
    Certificate? leaf;
    Certificate? intermediate;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          leaf = Certificate.read(reader.message());
        case 2:
          intermediate = Certificate.read(reader.message());
      }
    }
    return CertificateChain(leaf: leaf, intermediate: intermediate);
  }

  final Certificate? leaf;
  final Certificate? intermediate;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, leaf?.toBytes())
            ..bytes(2, intermediate?.toBytes()))
          .toBytes();
}

@immutable
final class Certificate {
  const Certificate({required this.details, required this.signature});

  factory Certificate.read(ProtoReader reader) {
    var details = Uint8List(0);
    var signature = Uint8List(0);
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          details = reader.bytes();
        case 2:
          signature = reader.bytes();
      }
    }
    return Certificate(details: details, signature: signature);
  }

  /// The bytes of a [CertificateDetails], which are what is signed.
  final Uint8List details;
  final Uint8List signature;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, details)
            ..bytes(2, signature))
          .toBytes();
}

@immutable
final class CertificateDetails {
  const CertificateDetails({this.serial, this.issuerSerial, this.key});

  factory CertificateDetails.read(ProtoReader reader) {
    int? serial;
    int? issuerSerial;
    Uint8List? key;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          serial = reader.uint32();
        case 2:
          issuerSerial = reader.uint32();
        case 3:
          key = reader.bytes();
      }
    }
    return CertificateDetails(
      serial: serial,
      issuerSerial: issuerSerial,
      key: key,
    );
  }

  final int? serial;

  /// The serial of the certificate that signs this one.
  final int? issuerSerial;
  final Uint8List? key;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..integer(1, serial)
            ..integer(2, issuerSerial)
            ..bytes(3, key))
          .toBytes();
}
