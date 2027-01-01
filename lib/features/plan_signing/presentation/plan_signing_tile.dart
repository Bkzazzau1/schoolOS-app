import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../data/plan_signing_api.dart';
import 'plans_to_sign_page.dart';

/// The duty the owner gives in Jobs & Delegation to let someone sign lesson plans.
const planSignDuty = 'lessonplans.sign';

/// Whether this person signs lesson plans, as far as this device knows: the principal (Secondary plans), a section
/// head (their stage's plans) or whoever holds [planSignDuty]. The owner signs from their own menu. The server
/// decides which plans each of them sees.
bool signsLessonPlans(
  SchoolMembership membership, {
  required Set<String> duties,
  required Set<String> jobRoles,
}) =>
    membership.role == SchoolRole.principal ||
    jobRoles.contains('sectionHead') ||
    duties.contains(planSignDuty);

/// Opens the lesson plans waiting for this person's signature.
Future<void> openPlansToSign(
  BuildContext context,
  SchoolMembership membership,
) {
  final api = PlanSigningScope.maybeOf(context);
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('Lesson plans')),
        body: PlansToSignPage(membership: membership, api: api),
      ),
    ),
  );
}
