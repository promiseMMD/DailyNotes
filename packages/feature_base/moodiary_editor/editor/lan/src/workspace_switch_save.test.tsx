// @vitest-environment jsdom
import React from 'react'
import {createRoot} from 'react-dom/client'
import {act,fireEvent,screen} from '@testing-library/react'
import {expect,it,vi} from 'vitest'
import type {JsonDoc,RichNote} from './api'

const ordinaryId='ordinary-test-id'
const bodyLabel='正文草稿'
const draftText='draft that must survive'
const doc=(text:string):JsonDoc=>({
  type:'doc',attrs:{v:2},content:[{type:'paragraph',content:[{type:'text',text}]}],
})
const api=vi.hoisted(()=>({
  session:vi.fn(async()=>true),
  list:vi.fn(async()=>[{id:'ordinary-test-id',title:'Pick this diary',preview:'',date:''}]),
  read:vi.fn<(id:string)=>Promise<RichNote>>(),
  save:vi.fn<(input:{id:string,title:string,document:JsonDoc,revision:string|null})=>Promise<{revision:string}>>(),
  topics:vi.fn(async()=>[]),
  month:vi.fn(),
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
  }}
})
vi.mock('./rich_canvas',()=>({
  RichCanvas:({initial,onChange}:{initial:JsonDoc,onChange:(next:JsonDoc)=>void})=>
    <textarea aria-label={bodyLabel}
      defaultValue={initial.content[0]?.content?.[0]?.text}
      onChange={e=>onChange(doc(e.target.value))}/>,
  RichPreview:()=>null,
}))
vi.mock('react-dom/client',async original=>{
  const client=await original<typeof import('react-dom/client')>()
  return {...client,createRoot:vi.fn(client.createRoot)}
})

it('waits for the ordinary save before mounting long records and reopens saved content',async()=>{
  const rootNode=document.createElement('div')
  rootNode.id='root'
  document.body.append(rootNode)
  vi.useFakeTimers({toFake:['setTimeout','clearTimeout']})
  vi.stubGlobal('WebSocket',class {close(){}})
  vi.stubGlobal('fetch',vi.fn())
  const confirm=vi.spyOn(window,'confirm').mockReturnValue(false)
  let source:RichNote={
    id:ordinaryId,title:'Pick this diary',text:'original text',revision:'r1',
    editable:true,document:doc('original text'),
  }
  api.read.mockImplementation(async id=>{
    expect(id).toBe(ordinaryId)
    return structuredClone(source)
  })
  let settle!:()=>void
  api.save.mockImplementation(snapshot=>new Promise(resolve=>{
    settle=()=>{
      source={...source,title:snapshot.title,document:structuredClone(snapshot.document),revision:'r2'}
      resolve({revision:'r2'})
    }
  }))
  const ordinary=()=>screen.getByRole('button',{name:'普通日记'})
  const monthly=()=>screen.getByRole('button',{name:'长期记录'})
  const edit=()=>screen.getByRole('textbox',{name:bodyLabel}) as HTMLTextAreaElement
  try {
    await act(async()=>{await import('./main')})
    await act(async()=>{fireEvent.click(screen.getByText('Pick this diary'))})
    const draft=edit()
    expect(draft.value).toBe('original text')
    fireEvent.change(draft,{target:{value:draftText}})
    fireEvent.click(screen.getByRole('button',{name:'保存到手机'}))
    fireEvent.click(monthly())
    expect(ordinary().getAttribute('aria-pressed')).toBe('true')
    expect(monthly().getAttribute('aria-pressed')).toBe('false')
    expect(screen.getByRole('status').textContent).toContain('正在保存，请完成后再切换')
    expect(edit()).toBe(draft)
    expect(edit().value).toBe(draftText)
    expect(api.topics).not.toHaveBeenCalled()
    expect(api.month).not.toHaveBeenCalled()
    expect(api.save.mock.calls).toEqual([[
      {id:ordinaryId,title:'Pick this diary',document:doc(draftText),revision:'r1'},
    ]])
    expect(confirm).not.toHaveBeenCalled()
    await act(async()=>{settle()})
    expect(screen.getByRole('status').textContent).toContain('已保存到手机')
    expect(edit()).toBe(draft)
    expect(edit().value).toBe(draftText)
    await act(async()=>{fireEvent.click(monthly())})
    expect(monthly().getAttribute('aria-pressed')).toBe('true')
    expect(screen.queryByRole('textbox',{name:bodyLabel})).toBeNull()
    expect(api.topics).toHaveBeenCalledTimes(1)
    await act(async()=>{fireEvent.click(ordinary())})
    expect(edit().value).toBe(draftText)
    expect(api.read.mock.calls).toEqual([[ordinaryId]])
    await act(async()=>{fireEvent.click(screen.getByText('Pick this diary'))})
    expect(api.read.mock.calls).toEqual([[ordinaryId],[ordinaryId]])
    expect(edit().value).toBe(draftText)
    await act(async()=>{await vi.advanceTimersByTimeAsync(3000)})
    expect(api.save).toHaveBeenCalledTimes(1)
    expect(confirm).not.toHaveBeenCalled()
  } finally {
    const root=vi.mocked(createRoot).mock.results[0]?.value
    if(root)act(()=>root.unmount())
    confirm.mockRestore()
    rootNode.remove()
    vi.unstubAllGlobals()
    vi.useRealTimers()
  }
})
