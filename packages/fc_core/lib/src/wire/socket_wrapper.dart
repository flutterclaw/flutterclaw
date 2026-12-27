import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A socket that passes everything on to [inner]. Subclasses replace what they
/// want to watch.
abstract base class SocketWrapper extends StreamView<Uint8List>
    implements Socket {
  SocketWrapper(this.inner) : super(inner);

  final Socket inner;

  @override
  Future<Object?> addStream(Stream<List<int>> stream) =>
      inner.addStream(stream);

  @override
  void add(List<int> data) => inner.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      inner.addError(error, stackTrace);

  @override
  Future<Object?> flush() => inner.flush();

  @override
  Future<Object?> close() => inner.close();

  @override
  void destroy() => inner.destroy();

  @override
  Future<Object?> get done => inner.done;

  @override
  Encoding get encoding => inner.encoding;

  @override
  set encoding(Encoding value) => inner.encoding = value;

  @override
  InternetAddress get address => inner.address;

  @override
  int get port => inner.port;

  @override
  InternetAddress get remoteAddress => inner.remoteAddress;

  @override
  int get remotePort => inner.remotePort;

  @override
  Uint8List getRawOption(RawSocketOption option) => inner.getRawOption(option);

  @override
  void setRawOption(RawSocketOption option) => inner.setRawOption(option);

  @override
  bool setOption(SocketOption option, bool enabled) =>
      inner.setOption(option, enabled);

  @override
  void write(Object? object) => inner.write(object);

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      inner.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => inner.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => inner.writeln(object);
}
