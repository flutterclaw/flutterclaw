import 'app_skill.dart';
import 'everyday_skills.dart';
import 'phone_skills.dart';
import 'tool_skills.dart';

/// A skill that ships with the app. It is not written to disk: an update of the
/// app updates it, and a skill of the user with the same name replaces it.
typedef BundledSkill = ({String category, String text});

const Map<String, BundledSkill> bundledSkills = {
  'daily-brief': (category: 'everyday', text: dailyBriefSkill),
  'expense-log': (category: 'everyday', text: expenseLogSkill),
  'health-check-in': (category: 'everyday', text: healthCheckInSkill),
  'meeting-notes': (category: 'everyday', text: meetingNotesSkill),
  'reading-list': (category: 'everyday', text: readingListSkill),
  'trip-planner': (category: 'everyday', text: tripPlannerSkill),
  'file-manager': (category: 'tools', text: fileManagerSkill),
  appSkillName: (category: 'tools', text: appSkill),
  'health-analyst': (category: 'tools', text: healthAnalystSkill),
  'memory-manager': (category: 'tools', text: memoryManagerSkill),
  'use-the-phone': (category: 'tools', text: useThePhoneSkill),
  'web-search': (category: 'tools', text: webSearchSkill),
};
