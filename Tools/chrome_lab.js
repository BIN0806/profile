// Appended to the extension module in the disposable copy only.
const observations = []
port = {postMessage: msg=>observations.push(msg)}
const origin='ORIGIN_HERE'
const wait=ms=>new Promise(r=>setTimeout(r,ms))
const report={}
function verify(ok,label){
 if(!ok)throw new Error(label)
 report[label]=true
}
async function lab(){
 const urls=Array.from({length:6},(_,n)=>origin+'/note/'+n)
 const item=crypto.randomUUID()
 const body={item,name:'CS',tracking:'group',urls,bounds:{left:35,top:30,width:720,height:560}}
 const current=async()=>(await chrome.storage.session.get('links')).links?.[item]
 const last=()=>observations.filter(m=>m.type==='snapshot').at(-1)
 const settle=async()=>{await wait(1350);await queue}
 verify(await launch(body),'created')
 await settle()
 const first=await current()
 const before=observations.filter(m=>m.type==="frame").at(-1)?.frame
 verify(before?.length===4 && before[2]>0,"capturedWindow")
 await chrome.windows.update(first.window,{width:650,height:480})
 await settle()
 const after=observations.filter(m=>m.type==="frame").at(-1)?.frame
 verify(after?.[2]===650&&after?.[3]===480,"trackedResize")
 await publish()
 const msg=observations.filter(m=>m.type==='groups').at(-1)
 verify(JSON.stringify(msg.groups[0].urls)===JSON.stringify(urls),'orderedSix')
 verify(await launch(body)&&(await current()).window===first.window,'repeat')
 await chrome.tabs.remove(first.ids.slice(-2))
 await settle()
 verify(last()?.urls.length===4,'retainedFour')
 await chrome.windows.remove(first.window)
 await settle()
 verify(last()?.urls.length===4,'preservedOnClose')
 verify(await launch({...body,urls:last().urls}),'reopened')
 await settle()
 const second=await current()
 verify(second.ids.length===4&&second.window!==first.window,'newWindowFour')
 await chrome.tabs.create({windowId:second.window,url:origin+'/outside'})
 for(const id of second.ids){
  await chrome.tabs.remove(id)
  await settle()
 }
 verify(last()?.empty===true && last()?.urls.length===0,'intentionalEmpty')
 report.passed=true
}
lab().catch(e=>report.error=String(e)).finally(()=>fetch(origin+'/TOKEN_HERE',{method:'POST',body:JSON.stringify(report)}))
