import 'package:web/web.dart' as web;

const _key = 'guest_cart';

String? readGuestCart() {
  try {
    return web.window.localStorage.getItem(_key);
  } on Object {
    return null;
  }
}

void writeGuestCart(String? value) {
  try {
    if (value == null) {
      web.window.localStorage.removeItem(_key);
    } else {
      web.window.localStorage.setItem(_key, value);
    }
  } on Object {
    // Without browser storage the cart lasts until the page is reloaded.
  }
}
