import { basename } from 'node:path'
import { lookup } from 'node:dns/promises'
import { isIP, BlockList } from 'node:net'

const blocked = new BlockList()
for (const cidr of ['0.0.0.0/8','10.0.0.0/8','100.64.0.0/10','127.0.0.0/8','169.254.0.0/16','172.16.0.0/12','192.168.0.0/16','224.0.0.0/3','::/128','::1/128','fc00::/7','fe80::/10','ff00::/8']) {
  const [ip, bits] = cidr.split('/')
  blocked.addSubnet(ip, Number(bits), isIP(ip) === 6 ? 'ipv6' : 'ipv4')
}

export async function publicSource(raw, resolve = lookup) {
  try {
    const url = new URL(raw)
    if (!['https:', 'http:'].includes(url.protocol) || url.username || url.password || url.port ||
        !url.hostname.includes('.') || isIP(url.hostname) || /\.(local|localhost|internal)\.?$/i.test(url.hostname)) return null
    const addresses = await resolve(url.hostname, { all: true })
    if (!addresses.length || addresses.some(({address, family}) => blocked.check(address, family === 6 ? 'ipv6' : 'ipv4'))) return null
    return url.href
  } catch { return null }
}

const clip = value => String(value ?? '').slice(0, 6000)
export function previews(name, args, result) {
  if (result.message?.isError) return []
  const meta = result.meta ?? {}
  if (name === 'web_search') {
    const seen = new Set(), pages = []
    for (const source of meta.sources ?? []) {
      try {
        const url = new URL(source.url)
        const key = url.href.split('#')[0]
        if (seen.has(key)) continue
        seen.add(key)
        pages.push({kind:'web', title:clip(source.title || url.hostname).slice(0,160), url:url.href})
      } catch {}
    }
    return pages
  }
  const title = basename(meta.path || args.file_path || args.path || '文件')
  if (name === 'read' || (name === 'str_replace_editor' && args.command === 'view')) {
    const text = meta.lines?.slice(0,100).map(line => line.number + '  ' + line.text).join('\n') ??
      result.message?.content?.find(block => block.type === 'text')?.text
    return text ? [{kind:'read', title, text:clip(text)}] : []
  }
  if (!['edit','write','apply_patch','str_replace_editor'].includes(name)) return []
  const files = new Map()
  for (const diff of meta.diffs ?? []) {
    const path = diff.path || title
    const previous = files.get(path) ?? ''
    if (previous.length < 6000) files.set(path, previous + clip(diff.oldText).split('\n').map(x => '− ' + x).join('\n') +
      '\n' + clip(diff.newText).split('\n').map(x => '+ ' + x).join('\n') + '\n')
  }
  if (name === 'apply_patch' && !meta.stopped) {
    for (const match of (args.input ?? '').matchAll(/^\*\*\* Add File: (.+)\n((?:^\+.*(?:\n|$))*)/gm)) files.set(match[1],match[2])
  }
  if (files.size) return [...files].map(([path,text]) => ({kind:'edit',title:basename(path),text:clip(text)}))
  const text = args.content ?? args.new_string ?? args.new_str ?? args.file_text
  return text != null ? [{kind:'edit',title,text:clip(text)}] : []
}
