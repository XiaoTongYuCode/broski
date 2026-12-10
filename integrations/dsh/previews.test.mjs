import test from 'node:test'
import assert from 'node:assert/strict'
import { previews, publicSource } from './previews.mjs'

test('reads only the returned lines and groups edits by file', () => {
  assert.deepEqual(previews('read', {}, {meta:{path:'/tmp/a.js',lines:[{number:20,text:'hello'}]}}),
    [{kind:'read', title:'a.js',text:'20  hello'}])
  const diffs = ['a','a','b'].map(path => ({path,oldText:'old',newText:'new'}))
  const cards = previews('apply_patch', {}, {meta:{diffs}})
  assert.equal(cards.length,2)
  assert.match(cards[0].text,/− old\n\+ new/)
  assert.deepEqual(previews('write',{content:'private'}, {message:{isError:true}}),[])
  assert.equal(previews('write',{content:'new',file_path:'a'}, {meta:{diffs:[]}})[0].text,'new')
})
test('uses structured search sources, deduplicates fragments, ignores prose links', () => {
  const sources = ['https://example.org/a#1','https://example.org/a#2','bad','https://example.org/b'].map(url=>({url}))
  const cards = previews('web_search',{}, {meta:{sources},message:{content:[{text:'https://ignored.org'}]}})
  assert.deepEqual(cards.map(c=>c.url),['https://example.org/a#1','https://example.org/b'])
})
test('automatic browsing checks scheme, credentials and resolved addresses', async () => {
  const resolve = async () => [{address:'93.184.216.34',family:4}]
  for (const url of ['file:///tmp/a','https://user:pass@example.org','http://localhost','https://127.0.0.1','https://x.local']) {
    assert.equal(await publicSource(url,resolve),null)
  }
  assert.equal(await publicSource('https://example.org',async()=>[{address:'10.0.0.1',family:4}]),null)
  assert.equal(await publicSource('https://example.org',resolve),'https://example.org/')
})
