// Imported only by the manual 0.0.1 build on the disposable Windows runner.
// Use the same React buttons, IPC, public GitHub feed and Rust verifier as end users.
import { invoke } from '@tauri-apps/api/core'
const request = (input) => invoke('request', {input})
const wait = ms => new Promise(resolve => setTimeout(resolve, ms))
async function click(label) {
  for (let i=0;i<600;i++) {
    const match = [...document.querySelectorAll('button')].find(
      b=>b.textContent.trim()===label && !b.disabled && b.offsetWidth>0)
    if (match) {match.click(); await wait(300); return}
    await wait(250)
  }
  throw Error('Missing control: '+label)
}
async function test(){
  await wait(2500)
  if ((await request({op:'info'})).version!=='0.0.1')throw Error('Wrong test version')
  await click('我的收藏')
  if (!document.querySelector('.tile-title')?.textContent.includes('Smoke'))throw Error('Saved favorite missing')
  await click('软件更新')
  await click('安装并重启')
  await click('取消')
  await wait(1000)
  if ((await request({op:'info'})).version!=='0.0.1')throw Error('Update ran without confirmation')
  await click('安装并重启')
  await request({op:'favorite',show:{id:'/detail/456',title:'Confirmation reached',poster:''},yes:true})
  await click('确认安装')
}
void test()
