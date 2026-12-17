import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/features/community/domain/community_models.dart';

void main() {
  // Exactly what the school server stores for a post: its own canonical fields
  // and no device-side `timeLabel`. This used to throw and leave the Community
  // screen on a spinner for every member as soon as one real post existed.
  final serverPost = <String, dynamic>{
    'id': 'post-1',
    'title': 'Welcome to the new term',
    'body': 'Welcome back, everyone.',
    'audience': 'wholeSchool',
    'visibility': 'schoolOnly',
    'mediaLabel': null,
    'author': 'Play Reviewer',
    'role': 'Proprietor',
    'authorMembershipId': 'membership-owner',
    'createdAt': '2026-12-17T17:30:00+00:00',
    'updatedAt': '2026-12-17T17:30:00+00:00',
  };

  test('a post that came from the school server opens, with a time label worked out from its date', () {
    final post = CommunityPost.fromJson(serverPost);
    expect(post.title, 'Welcome to the new term');
    expect(post.author, 'Play Reviewer');
    expect(post.audience, CommunityAudience.wholeSchool);
    expect(post.timeLabel, isNotEmpty);
  });

  test('a label the device wrote itself is kept', () {
    final post = CommunityPost.fromJson({...serverPost, 'timeLabel': 'Just now · offline'});
    expect(post.timeLabel, 'Just now · offline');
  });

  test('an audience this version does not know falls back instead of failing', () {
    final post = CommunityPost.fromJson({...serverPost, 'audience': 'someNewAudience'});
    expect(post.audience, CommunityAudience.wholeSchool);
  });

  test('time labels read naturally', () {
    final now = DateTime(2026, 12, 17, 18, 0);
    expect(communityTimeLabel(now.subtract(const Duration(seconds: 20)), now: now), 'Just now');
    expect(communityTimeLabel(now.subtract(const Duration(minutes: 12)), now: now), '12 min ago');
    expect(communityTimeLabel(now.subtract(const Duration(hours: 3)), now: now), '3 hr ago');
    expect(communityTimeLabel(now.subtract(const Duration(hours: 30)), now: now), 'Yesterday');
    expect(communityTimeLabel(now.subtract(const Duration(days: 4)), now: now), '4 days ago');
    expect(communityTimeLabel(DateTime(2026, 11, 2, 9), now: now), '2 Nov 2026');
  });
}
