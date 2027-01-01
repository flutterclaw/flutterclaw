import '../../api/tool.dart';
import '../../kernel/kernel.dart';

/// The tool that opens a page in a browser, which runs scripts and where the user
/// can sign in.
const String browserTool = 'browser_navigate';

/// Whether the agent can open a page in a browser.
bool hasBrowser(Kernel kernel, ToolContext context) => kernel.tools
    .toolsOf(context.agentId, by: context.principal)
    .any((tool) => tool.isEnabled && tool.descriptor.name == browserTool);
