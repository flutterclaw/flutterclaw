// The MCP server of the phone: the client library of the protocol, and Hermes.
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { check, finish, gateway, hermesHome, run, scenario } from './lab.mts'

const phone = await gateway()
const key = (await phone.say('agent-key Homelab', 'key')).token, url = `${phone.api}/mcp`
const library = createRequire(`${process.env.MCP_CLIENT}/`).resolve('@modelcontextprotocol/client')
const { Client, StreamableHTTPClientTransport } = await import(pathToFileURL(library.replace(/\.cjs$/, '.mjs')).href)
const connect = async (token: string) => {
  const client = new Client({ name: 'hermes-conformance', version: '1.0.0' })
  await client.connect(new StreamableHTTPClientTransport(new URL(url), { requestInit: { headers: { Authorization: `Bearer ${token}` } } }))
  return client
}
const it = (client: string, feature: string, body: () => Promise<string | void>) => scenario(client, feature, body)

await it('MCP client library', 'connect, list, call', async () => {
  const client = await connect(key), { tools } = await client.listTools()
  check(tools.some((tool: any) => tool.name === 'phone_status'), JSON.stringify(tools))
  const said = await client.callTool({ name: 'phone_status', arguments: {} }); check(!said.isError && /2\.0\.0/.test(JSON.stringify(said.content)), JSON.stringify(said))
  await client.close()
  return `tools: ${tools.map((tool: any) => tool.name)}`
})
await it('MCP client library', 'only tools of the phone', async () => {
  const client = await connect(key), { tools } = await client.listTools()
  check(!tools.some((tool: any) => ['terminal', 'read_file', 'memory'].includes(tool.name)), 'it offers more than the tools of the phone')
  const refused = await client.callTool({ name: 'terminal', arguments: { command: 'id' } }).then((r: any) => r.isError, () => true); check(refused, 'a command ran'); await client.close()
})
await it('MCP client library', 'a wrong key', async () => { const said = await connect('nonsense').then(() => null, (e: any) => String(e.message ?? e)); check(said, 'it was let in'); return said.slice(0, 120) })
await it('hermes mcp', 'add, test', async () => {
  const env = { ...hermesHome('mcp', `model: {provider: custom:mock, default: mock-1}
mcp_servers: {phone: {url: "${url}", headers: {Authorization: "Bearer ${key}"}}}
updates: {check: false}
`), ...(process.env.MCP_SDK ? { PYTHONPATH: process.env.MCP_SDK } : {}) }
  const { code, text } = await run(['hermes', 'mcp', 'test', 'phone'], { env }); check(code === 0 && /phone_status/.test(text), `${code}: ${text}`)
})
await phone.stop(); finish()
