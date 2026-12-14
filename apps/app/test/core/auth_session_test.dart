import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_app/core/auth/auth_session.dart';

void main() {
  group('AuthSession.can', () {
    test('owner permissions apply to properties created after sign-in', () {
      const ownerSession = AuthSession(
        userId: 'owner-1',
        email: 'owner@example.test',
        name: 'Owner',
        roleKey: 'owner_admin',
        roleName: 'Owner',
        permissions: {'property.read', 'property.manage'},
        propertyIds: {},
        organizationId: 'org-1',
        membershipId: 'membership-1',
      );

      expect(ownerSession.can('property.read'), isTrue);
      expect(
        ownerSession.can('property.read', propertyId: 'new-property'),
        isTrue,
      );
      expect(
        ownerSession.can('property.manage', propertyId: 'new-property'),
        isTrue,
      );
      expect(ownerSession.can('tenant.read'), isFalse);
    });

    test('non-owner property permissions remain restricted to assignments', () {
      const managerSession = AuthSession(
        userId: 'manager-1',
        email: 'manager@example.test',
        name: 'Manager',
        roleKey: 'manager',
        roleName: 'Manager',
        permissions: {'property.read'},
        propertyIds: {'property-1'},
        organizationId: 'org-1',
        membershipId: 'membership-2',
      );

      expect(managerSession.can('property.read'), isTrue);
      expect(
        managerSession.can('property.read', propertyId: 'property-1'),
        isTrue,
      );
      expect(
        managerSession.can('property.read', propertyId: 'property-2'),
        isFalse,
      );
    });
  });
}
