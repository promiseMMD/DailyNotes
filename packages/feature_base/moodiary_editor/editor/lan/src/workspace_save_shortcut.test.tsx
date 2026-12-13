// @vitest-environment jsdom
import React from 'react'
import {createRoot} from 'react-dom/client'
import {act,fireEvent,screen,within} from '@testing-library/react'
import {expect,it,vi} from 'vitest'
import type {JsonDoc,RichNote} from './api'
import type {MonthBlock,MonthRevision,MonthSnapshot} from './month_api'

const ordinaryId='ordinary-test-shortcut'
const topicId='aac26e25-4a1d-4b4c-b256-9b0c347d36e2'
const doc=(text:string):JsonDoc=>({type:'doc',attrs:{v:2},content:[
  {type:'paragraph',content:text?[{type:'text',text}]:[]},
]})
const textOf=(d:JsonDoc)=>d.content[0]?.content?.[0]?.text??''
const api=vi.hoisted(()=>({
  session:vi.fn(async()=>true),
  list:vi.fn(async()=>[{id:'ordinary-test-shortcut',title:'Ordinary target',preview:'',date:''}]),
  read:vi.fn<(id:string)=>Promise<RichNote>>(),
  save:vi.fn<(input:{id:string,title:string,document:JsonDoc,revision:string|null})=>Promise<{revision:string}>>(),
  topics:vi.fn(),
  month:vi.fn<(topicId:string,monthKey:string)=>Promise<MonthSnapshot>>(),
  append:vi.fn<(topicId:string,monthKey:string,request:MonthRevision)=>Promise<MonthBlock>>(),
}))
vi.mock('./month_api',async original=>{
  const module=await original<typeof import('./month_api')>()
  return {...module,MonthApiClient:class {
    session=api.session
    list=api.list
    read=api.read
    save=api.save
    topics=api.topics
    month=api.month
    append=api.append
  }}
})
vi.mock('./rich_canvas',()=>({
  RichCanvas:({initial,onChange,disabled}:{initial:JsonDoc,onChange:(next:JsonDoc)=>void,disabled?:boolean})=>
    <textarea aria-label='草稿正文' defaultValue={textOf(initial)} readOnly={disabled}
      onChange={e=>onChange(doc(e.target.value))}/>,
  RichPreview:({document}:{document:JsonDoc})=><div>{textOf(document)}</div>,
}))
vi.mock('react-dom/client',async original=>{
  const client=await original<typeof import('react-dom/client')>()
  return {...client,createRoot:vi.fn(client.createRoot)}
})

it('dispatches save shortcuts only to the active ordinary diary or month draft',async()=>{
  const mount=document.createElement('div')
  mount.id='root'
  document.body.append(mount)
  vi.useFakeTimers({toFake:['setTimeout','clearTimeout','Date']})
  vi.setSystemTime(new Date(2026,11,12,10))
  vi.stubGlobal('WebSocket',class {close(){}})
  vi.stubGlobal('fetch',vi.fn())
  api.read.mockImplementation(async id=>({
    id,title:'Ordinary target',text:'ordinary before',revision:'r1',editable:true,document:doc('ordinary before'),
  }))
  api.save.mockResolvedValue({revision:'r2'})
  api.topics.mockResolvedValue([{id:topicId,title:'Test month topic',months:['2026-12'],legacyCount:0}])
  const blocks:MonthBlock[]=[]
  api.month.mockImplementation(async(id,month)=>({
    topicId:id,monthKey:month,schemaVersion:1,syncState:'local_only',blocks:[...blocks],
  }))
  let finish!:()=>void
  api.append.mockImplementation((id,month,request)=>new Promise(resolve=>{
    finish=()=>{
      const saved={...request,topicId:id,monthKey:month,
        editedAtMs:request.occurredAtMs,createdAtMs:request.occurredAtMs,
      }
      blocks.push(saved)
      resolve(saved)
    }
  }))
  const windowChord=vi.fn()
  window.addEventListener('keydown',windowChord)
  const saveKey=(field:HTMLElement,metaKey=false)=>{
    expect(document.activeElement).toBe(field)
    return fireEvent.keyDown(field,{key:'s',ctrlKey:!metaKey,metaKey,cancelable:true,bubbles:true})
  }
  try {
    await act(async()=>{await import('./main')})
    await act(async()=>{fireEvent.click(screen.getByText('Ordinary target'))})
    const ordinary=screen.getByRole('textbox',{name:'草稿正文'})
    ordinary.focus()
    fireEvent.change(ordinary,{target:{value:'ordinary via keyboard'}})
    await act(async()=>{expect(saveKey(ordinary)).toBe(false)})
    expect(windowChord).toHaveBeenCalledTimes(1)
    expect(api.save.mock.calls).toEqual([[
      {id:ordinaryId,title:'Ordinary target',document:doc('ordinary via keyboard'),revision:'r1'},
    ]])
    expect(api.append).not.toHaveBeenCalled()

    await act(async()=>{fireEvent.click(screen.getByRole('button',{name:'长期记录'}))})
    const append=screen.getByRole<HTMLButtonElement>('button',{name:'＋ 追加记录'})
    expect(append.disabled).toBe(false)
    fireEvent.click(append)
    const dialog=screen.getByRole('dialog')
    const monthly=within(dialog).getByRole('textbox',{name:'草稿正文'})
    monthly.focus()
    fireEvent.change(monthly,{target:{value:'monthly via keyboard'}})
    await act(async()=>{expect(saveKey(monthly,true)).toBe(false)})
    expect(api.append).toHaveBeenCalledTimes(1)
    const [id,month,request]=api.append.mock.calls[0]!
    expect(id).toBe(topicId)
    expect(month).toBe('2026-12')
    expect(request).toMatchObject({
      kind:'entry',dayKey:'2026-12-12',document:doc('monthly via keyboard'),
      blockId:expect.any(String),operationId:expect.any(String),
    })
    expect(windowChord).toHaveBeenCalledTimes(1)
    expect(api.save).toHaveBeenCalledTimes(1)
    await act(async()=>{expect(saveKey(monthly,true)).toBe(false)})
    expect(api.append).toHaveBeenCalledTimes(1)
    expect(windowChord).toHaveBeenCalledTimes(1)
    await act(async()=>{finish()})
    expect(screen.queryByRole('dialog')).toBeNull()
    expect(screen.getByText('monthly via keyboard').closest('article')?.dataset.blockId).toBe(request.blockId)
    await act(async()=>{await vi.advanceTimersByTimeAsync(2500)})
    expect(api.append).toHaveBeenCalledTimes(1)
    expect(api.save).toHaveBeenCalledTimes(1)
  } finally {
    const root=vi.mocked(createRoot).mock.results[0]?.value
    if(root)act(()=>root.unmount())
    window.removeEventListener('keydown',windowChord)
    mount.remove()
    vi.unstubAllGlobals()
    vi.useRealTimers()
  }
})
