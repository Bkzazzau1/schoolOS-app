import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../data/papers_api.dart';
import 'question_papers_page.dart';

/// The duty the owner gives in Jobs & Delegation to let someone approve question papers.
const paperApproveDuty = 'papers.approve';

/// Whether this person reviews question papers, as far as this device knows: the principal (Secondary papers), a
/// section head (their stage's papers) or whoever holds [paperApproveDuty]. The owner reviews from their own menu.
/// The server decides which papers each of them sees.
bool reviewsPapers(SchoolMembership membership, {required Set<String> duties, required Set<String> jobRoles}) =>
    membership.role == SchoolRole.principal || jobRoles.contains('sectionHead') || duties.contains(paperApproveDuty);

/// Opens Question Papers on the papers waiting for review.
Future<void> openPapersForReview(BuildContext context, SchoolMembership membership) {
  final api = PapersScope.maybeOf(context);
  return Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      appBar: AppBar(title: const Text('Question papers')),
      body: QuestionPapersPage(membership: membership, api: api, initialView: 'review'),
    ),
  ));
}
