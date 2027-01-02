import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'service_words.dart';

extension ConnectorWords on Words {
  /// What [connector] is for, in a few words.
  String connectorAbout(Connector connector) => switch (connector.id) {
    'notion' => connectorNotionAbout,
    'evernote' => connectorEvernoteAbout,
    'airtable' => connectorAirtableAbout,
    'coda' => connectorCodaAbout,
    'mem' => connectorMemAbout,
    'readwise' => connectorReadwiseAbout,
    'raindrop' => connectorRaindropAbout,
    'dropbox' => connectorDropboxAbout,
    'todoist' => connectorTodoistAbout,
    'ticktick' => connectorTicktickAbout,
    'clickup' => connectorClickupAbout,
    'monday' => connectorMondayAbout,
    'atlassian' => connectorAtlassianAbout,
    'linear' => connectorLinearAbout,
    'superlist' => connectorSuperlistAbout,
    'granola' => connectorGranolaAbout,
    'fireflies' => connectorFirefliesAbout,
    'cal' => connectorCalAbout,
    'canva' => connectorCanvaAbout,
    'miro' => connectorMiroAbout,
    'wix' => connectorWixAbout,
    'webflow' => connectorWebflowAbout,
    'mercadolibre' => connectorMercadolibreAbout,
    'mercadopago' => connectorMercadopagoAbout,
    'paypal' => connectorPaypalAbout,
    'stripe' => connectorStripeAbout,
    'square' => connectorSquareAbout,
    'mailchimp' => connectorMailchimpAbout,
    'jotform' => connectorJotformAbout,
    'attio' => connectorAttioAbout,
    'intercom' => connectorIntercomAbout,
    'kiwi' => connectorKiwiAbout,
    'trivago' => connectorTrivagoAbout,
    'instacart' => connectorInstacartAbout,
    'github' => connectorGithubAbout,
    'gitlab' => connectorGitlabAbout,
    'vercel' => connectorVercelAbout,
    'netlify' => connectorNetlifyAbout,
    'cloudflare' => connectorCloudflareAbout,
    'supabase' => connectorSupabaseAbout,
    'neon' => connectorNeonAbout,
    'sentry' => connectorSentryAbout,
    'posthog' => connectorPosthogAbout,
    'huggingface' => connectorHuggingfaceAbout,
    'deepwiki' => connectorDeepwikiAbout,
    'zapier' => connectorZapierAbout,
    'make' => connectorMakeAbout,
    _ => connector.about,
  };

  String connectorKind(ConnectorKind kind) => switch (kind) {
    ConnectorKind.notes => connectorKindNotes,
    ConnectorKind.tasks => connectorKindTasks,
    ConnectorKind.meetings => connectorKindMeetings,
    ConnectorKind.design => connectorKindDesign,
    ConnectorKind.business => connectorKindBusiness,
    ConnectorKind.shopping => connectorKindShopping,
    ConnectorKind.development => connectorKindDevelopment,
    ConnectorKind.everything => connectorKindEverything,
  };

  /// Why [service] was not connected.
  String connectTrouble(
    Trouble trouble,
    String service, {
    List<String> secrets = const [],
  }) => switch (SignInProblem.values.asNameMap()[trouble.reason]) {
    SignInProblem.declined => connectorDeclined(service),
    SignInProblem.ended => connectorTooLong,
    SignInProblem.notOffered => connectorNotOffered(service),
    _ => serviceTrouble(trouble, secrets: secrets),
  };
}
