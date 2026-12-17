import 'walkthrough_manual.dart' as journeys;

// Include the existing five UI journeys in the standard regression command.
// They use a test-only backend; production authentication remains Supabase.
Future<void> main() => journeys.main();
