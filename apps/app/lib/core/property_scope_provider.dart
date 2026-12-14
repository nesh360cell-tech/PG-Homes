import 'package:flutter_riverpod/flutter_riverpod.dart';

class PropertyScope extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? propertyId) {
    state = propertyId;
  }
}

final propertyScopeProvider = NotifierProvider<PropertyScope, String?>(
  PropertyScope.new,
);
