import 'phone_error.dart';
import 'pictures.dart';

/// Opens PDF files with the functions of the system.
abstract interface class Papers {
  /// Throws [PhoneFailed], saying which, when the file is not a PDF, when it
  /// needs a password, or when [password] is wrong.
  Future<Paper> open(String path, {String? password});
}

abstract interface class Paper {
  int get pages;

  /// Text of a page, counted from 1. Empty when the page is a picture.
  Future<String> text(int page);

  /// How a page looks, with its longer side at most [maxSize].
  Future<PhoneFile> picture(int page, {int maxSize = 1600});

  Future<void> close();
}
