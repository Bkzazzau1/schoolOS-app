import 'dart:io';

import 'package:flutter/foundation.dart';

/// Whether this build may start a payment for **SkulGen's own subscription**.
///
/// Google Play requires digital services sold inside an Android app to go
/// through Play Billing, and forbids pointing people at another way to pay
/// from inside the app. SkulGen's subscription is paid through Paystack, so
/// the Android app shows invoices and their status but never starts, or
/// advertises, a checkout for them.
///
/// This is only about the subscription a school owner pays SkulGen. School
/// fees a parent pays a school are payment for a real-world service, which
/// Play does not restrict, and are not affected.
bool get subscriptionCheckoutAllowed =>
    debugSubscriptionCheckoutAllowedOverride ?? !(!kIsWeb && Platform.isAndroid);

/// Tests set this to stand in for a platform; always reset it to null after.
@visibleForTesting
bool? debugSubscriptionCheckoutAllowedOverride;

/// What an owner sees in place of the pay button where it is not offered.
const subscriptionCheckoutUnavailableMessage =
    'This invoice cannot be paid in the Android app.';
