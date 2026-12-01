import 'dart:js_interop';

import 'package:web/web.dart' as web;

// Older browsers can open file inputs without exposing the activation API.
@JS('navigator.userActivation')
external web.UserActivation? get _activation;

bool get canShowFilePicker => _activation?.isActive ?? true;
