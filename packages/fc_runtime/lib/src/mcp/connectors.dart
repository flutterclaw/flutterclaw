import 'package:meta/meta.dart';

import '../api/mcp_server.dart';
import 'mcp_settings.dart' show originOfServer;
import 'registered_app.dart';

/// How the user connects a service.
enum ConnectorLogin {
  /// In the browser, with their account there.
  signIn,

  /// With a key that they make at [Connector.keyPage].
  key,

  /// Anybody may use it.
  none,
}

/// What a service is for.
enum ConnectorKind {
  notes,
  tasks,
  meetings,
  design,
  business,
  shopping,
  development,
  everything,
}

/// A service whose MCP server is known to work with this app.
@immutable
final class Connector {
  const Connector(
    this.id,
    this.title,
    this._address,
    this.kind,
    this.about, {
    this.login = ConnectorLogin.signIn,
    this._keyPage,
    this.app,
  });

  /// The name its server gets.
  final String id;

  /// Its name as people know it. The same in every language.
  final String title;
  final String _address;
  final ConnectorKind kind;

  /// What it is for, in English, for models and for the search.
  final String about;
  final ConnectorLogin login;
  final String? _keyPage;

  /// Null for a service to which the app introduces itself.
  final RegisteredApp? app;

  Uri get url => Uri.parse(_address);

  Uri? get keyPage => _keyPage == null ? null : Uri.parse(_keyPage);

  McpServer get server => McpServer(name: id, url: url, title: title);

  /// Whether [server] is this service, whatever the user calls it.
  bool isBehind(McpServer server) => switch (server.url) {
    final url? =>
      originOfServer(url) == originOfServer(this.url) &&
          _bare(url.path) == _bare(this.url.path),
    null => false,
  };

  static String _bare(String path) =>
      path.endsWith('/') ? path.substring(0, path.length - 1) : path;

  /// As it is offered when the app is registered there as [appId]. Null when it
  /// cannot be connected without that.
  Connector? _offered(String appId) => switch (app) {
    null => this,
    _ when appId.isEmpty => _keyPage == null ? null : this,
    final app => Connector(
      id,
      title,
      _address,
      kind,
      about,
      keyPage: _keyPage,
      app: app.withId(appId),
    ),
  };

  static Connector? find(String id) =>
      connectors.where((connector) => connector.id == id).firstOrNull;

  static Connector? of(McpServer server) =>
      connectors.where((connector) => connector.isBehind(server)).firstOrNull;
}

/// The services that the app offers by name, the most wanted of each kind first.
///
/// Each was seen to let apps introduce themselves that it does not know yet and to
/// send the browser back to the phone, or to need no account. One where the app
/// has to be registered by hand is only here when whoever built it has done that,
/// or when it takes a key as well. Otherwise its page would end in an error.
List<Connector> get connectors => _connectors;

List<Connector> _connectors = connectorsWith(const {
  'dropbox': String.fromEnvironment('DROPBOX_APP_KEY'),
  'github': String.fromEnvironment('GITHUB_CLIENT_ID'),
});

/// The services for an app that is registered as [appIds] says, by the ids of
/// the connectors.
List<Connector> connectorsWith(Map<String, String> appIds) =>
    List.unmodifiable([
      for (final connector in _known)
        ?connector._offered(appIds[connector.id]?.trim() ?? ''),
    ]);

/// Lets a test have an app that is registered, or not.
@visibleForTesting
set connectors(List<Connector> connectors) => _connectors = connectors;

const List<Connector> _known = [
  Connector(
    'notion',
    'Notion',
    'https://mcp.notion.com/mcp',
    ConnectorKind.notes,
    'Pages, notes, wikis and databases in Notion',
  ),
  Connector(
    'evernote',
    'Evernote',
    'https://mcp.evernote.com/mcp',
    ConnectorKind.notes,
    'Notes and notebooks in Evernote',
  ),
  Connector(
    'airtable',
    'Airtable',
    'https://mcp.airtable.com/mcp',
    ConnectorKind.notes,
    'Tables, bases and records in Airtable',
  ),
  Connector(
    'coda',
    'Coda',
    'https://coda.io/apis/mcp',
    ConnectorKind.notes,
    'Documents and tables in Coda',
  ),
  Connector(
    'mem',
    'Mem',
    'https://mcp.mem.ai/mcp',
    ConnectorKind.notes,
    'Notes in Mem',
  ),
  Connector(
    'readwise',
    'Readwise',
    'https://mcp2.readwise.io/mcp',
    ConnectorKind.notes,
    'Highlights from books and articles, and saved reading in Reader',
  ),
  Connector(
    'raindrop',
    'Raindrop.io',
    'https://api.raindrop.io/rest/v2/ai/mcp',
    ConnectorKind.notes,
    'Bookmarks and saved links',
  ),
  Connector(
    'dropbox',
    'Dropbox',
    'https://mcp.dropbox.com/mcp',
    ConnectorKind.notes,
    'Files and folders in Dropbox, and links to share them',
    app: RegisteredApp(
      scope:
          'account_info.read files.metadata.read files.metadata.write '
          'files.content.read files.content.write sharing.read sharing.write '
          'file_requests.read file_requests.write',
      // Registered there one by one.
      ports: [28741, 28742, 28743],
      // Without it the sign-in ends after four hours.
      parameters: {'token_access_type': 'offline'},
    ),
  ),
  Connector(
    'todoist',
    'Todoist',
    'https://ai.todoist.net/mcp',
    ConnectorKind.tasks,
    'To-do lists, tasks and reminders in Todoist',
  ),
  Connector(
    'ticktick',
    'TickTick',
    'https://mcp.ticktick.com',
    ConnectorKind.tasks,
    'To-do lists, tasks and habits in TickTick',
  ),
  Connector(
    'clickup',
    'ClickUp',
    'https://mcp.clickup.com/mcp',
    ConnectorKind.tasks,
    'Projects, tasks and documents in ClickUp',
  ),
  Connector(
    'monday',
    'monday.com',
    'https://mcp.monday.com/mcp',
    ConnectorKind.tasks,
    'Boards, projects and tasks in monday.com',
  ),
  Connector(
    'atlassian',
    'Jira and Confluence',
    'https://mcp.atlassian.com/v1/mcp',
    ConnectorKind.tasks,
    'Issues and projects in Jira, pages in Confluence, both of Atlassian',
  ),
  Connector(
    'linear',
    'Linear',
    'https://mcp.linear.app/mcp',
    ConnectorKind.tasks,
    'Issues, projects and roadmaps in Linear',
  ),
  Connector(
    'superlist',
    'Superlist',
    'https://app.superlist.com/mcp',
    ConnectorKind.tasks,
    'Lists and tasks in Superlist',
  ),
  Connector(
    'granola',
    'Granola',
    'https://mcp.granola.ai/mcp',
    ConnectorKind.meetings,
    'Notes of meetings in Granola',
  ),
  Connector(
    'fireflies',
    'Fireflies',
    'https://api.fireflies.ai/mcp',
    ConnectorKind.meetings,
    'Transcripts and summaries of meetings and calls in Fireflies',
  ),
  Connector(
    'cal',
    'Cal.com',
    'https://mcp.cal.com/mcp',
    ConnectorKind.meetings,
    'Appointments, bookings and free times in Cal.com',
  ),
  Connector(
    'canva',
    'Canva',
    'https://mcp.canva.com/mcp',
    ConnectorKind.design,
    'Designs, posters, slides and posts for social media in Canva',
  ),
  Connector(
    'miro',
    'Miro',
    'https://mcp.miro.com',
    ConnectorKind.design,
    'Boards and diagrams in Miro',
  ),
  Connector(
    'wix',
    'Wix',
    'https://mcp.wix.com/mcp',
    ConnectorKind.design,
    'Websites and online shops made with Wix',
  ),
  Connector(
    'webflow',
    'Webflow',
    'https://mcp.webflow.com/mcp',
    ConnectorKind.design,
    'Websites and their content in Webflow',
  ),
  Connector(
    'mercadolibre',
    'Mercado Libre',
    'https://mcp.mercadolibre.com/mcp',
    ConnectorKind.business,
    'Sales, listings and questions of sellers on Mercado Libre',
  ),
  Connector(
    'mercadopago',
    'Mercado Pago',
    'https://mcp.mercadopago.com/mcp',
    ConnectorKind.business,
    'Payments and integrations of Mercado Pago',
  ),
  Connector(
    'paypal',
    'PayPal',
    'https://mcp.paypal.com/mcp',
    ConnectorKind.business,
    'Invoices, payments and orders in PayPal',
  ),
  Connector(
    'stripe',
    'Stripe',
    'https://mcp.stripe.com',
    ConnectorKind.business,
    'Customers, payments, invoices and subscriptions in Stripe',
  ),
  Connector(
    'square',
    'Square',
    'https://mcp.squareup.com/mcp',
    ConnectorKind.business,
    'Sales, orders, customers and stock in Square',
  ),
  Connector(
    'mailchimp',
    'Mailchimp',
    'https://mcp.mailchimp.com/mcp',
    ConnectorKind.business,
    'Newsletters, campaigns and audiences in Mailchimp',
  ),
  Connector(
    'jotform',
    'Jotform',
    'https://mcp.jotform.com',
    ConnectorKind.business,
    'Forms and their answers in Jotform',
  ),
  Connector(
    'attio',
    'Attio',
    'https://mcp.attio.com/mcp',
    ConnectorKind.business,
    'Contacts, companies and deals, a CRM',
  ),
  Connector(
    'intercom',
    'Intercom',
    'https://mcp.intercom.com/mcp',
    ConnectorKind.business,
    'Conversations with customers and their contacts in Intercom',
  ),
  Connector(
    'kiwi',
    'Kiwi.com',
    'https://mcp.kiwi.com',
    ConnectorKind.shopping,
    'Searches flights and compares their prices',
    login: ConnectorLogin.none,
  ),
  Connector(
    'trivago',
    'trivago',
    'https://mcp.trivago.com/mcp',
    ConnectorKind.shopping,
    'Searches hotels and compares their prices',
    login: ConnectorLogin.none,
  ),
  Connector(
    'instacart',
    'Instacart',
    'https://mcp.instacart.com/mcp',
    ConnectorKind.shopping,
    'Makes shopping lists and recipes for groceries at Instacart',
    login: ConnectorLogin.none,
  ),
  Connector(
    'github',
    'GitHub',
    'https://api.githubcopilot.com/mcp/',
    ConnectorKind.development,
    'Repositories, issues, pull requests and code on GitHub',
    login: ConnectorLogin.key,
    keyPage: 'https://github.com/settings/personal-access-tokens/new',
    // It wants a secret of an app that the browser comes back to.
    app: RegisteredApp(scope: 'repo read:org read:user', usesCode: true),
  ),
  Connector(
    'gitlab',
    'GitLab',
    'https://gitlab.com/api/v4/mcp',
    ConnectorKind.development,
    'Projects, issues, merge requests and pipelines on GitLab',
  ),
  Connector(
    'vercel',
    'Vercel',
    'https://mcp.vercel.com',
    ConnectorKind.development,
    'Projects, deployments and logs in Vercel',
  ),
  Connector(
    'netlify',
    'Netlify',
    'https://netlify-mcp.netlify.app/mcp',
    ConnectorKind.development,
    'Websites and deployments in Netlify',
  ),
  Connector(
    'cloudflare',
    'Cloudflare',
    'https://mcp.cloudflare.com/mcp',
    ConnectorKind.development,
    'Domains, DNS and Workers in Cloudflare',
  ),
  Connector(
    'supabase',
    'Supabase',
    'https://mcp.supabase.com/mcp',
    ConnectorKind.development,
    'Projects and databases in Supabase',
  ),
  Connector(
    'neon',
    'Neon',
    'https://mcp.neon.tech/mcp',
    ConnectorKind.development,
    'Postgres databases in Neon',
  ),
  Connector(
    'sentry',
    'Sentry',
    'https://mcp.sentry.dev/mcp',
    ConnectorKind.development,
    'Errors and performance of apps in Sentry',
  ),
  Connector(
    'posthog',
    'PostHog',
    'https://mcp.posthog.com/mcp',
    ConnectorKind.development,
    'Product analytics, feature flags and experiments in PostHog',
  ),
  Connector(
    'huggingface',
    'Hugging Face',
    'https://huggingface.co/mcp',
    ConnectorKind.development,
    'Searches models, datasets and papers on Hugging Face',
  ),
  Connector(
    'deepwiki',
    'DeepWiki',
    'https://mcp.deepwiki.com/mcp',
    ConnectorKind.development,
    'Explains the code of public GitHub repositories',
    login: ConnectorLogin.none,
  ),
  Connector(
    'zapier',
    'Zapier',
    'https://mcp.zapier.com/api/v1/connect',
    ConnectorKind.everything,
    'Reaches thousands of other apps through Zapier, such as Google Sheets, '
        'Slack, Trello or HubSpot',
  ),
  Connector(
    'make',
    'Make',
    'https://mcp.make.com',
    ConnectorKind.everything,
    'Runs automations that were built in Make',
  ),
];
