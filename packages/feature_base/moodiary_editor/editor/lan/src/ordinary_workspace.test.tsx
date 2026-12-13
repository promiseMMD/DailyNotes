// @vitest-environment jsdom
import React from 'react'
import {createRoot} from 'react-dom/client'
import {act,fireEvent,screen} from '@testing-library/react'
import {expect,it,vi} from 'vitest'
import type {JsonDoc} from './api'

const api=vi.hoisted(()=>({
  session:vi.fn(async()=>true),
  list:vi.fn(async()=>[{id:'1',title:'First'},{id:'2',title:'Second'}]),
  read:vi.fn(async(id:string)=>({
    id,title:id==='1'?'First':'Second',revision:'r1',editable:true,
    document:{type:'doc',attrs:{v:2},content:[{type:'paragraph'}]},
  })),
  save:vi.fn(),
}))
vi.mock('./month_api',()=>({MonthApiClient:class {
  session=api.session
  list=api.list
  read=api.read
  save=api.save
}}))
vi.mock('./month_workspace',()=>({MonthWorkspace:()=>null}))
vi.mock('./rich_canvas',()=>({
  RichCanvas:({onChange}:{onChange:(doc:JsonDoc)=>void})=>
    <textarea aria-label="正文草稿" onChange={e=>onChange({
      type:'doc',attrs:{v:2},content:[
        {type:'paragraph',content:[{type:'text',text:e.target.value}]},
      ],
    })}/>,
}))
vi.mock('react-dom/client',async original=>{
  const client=await original<typeof import('react-dom/client')>()
  return {...client,createRoot:vi.fn(client.createRoot)}
})

it('keeps the ordinary draft and selection across A/B/C without extra I/O',async()=>{
  const host=document.createElement('div')
  host.id='root'
  document.body.append(host)
  vi.useFakeTimers({toFake:['setTimeout','clearTimeout']})
  const fetch=vi.fn()
  const socket=vi.fn(class {close(){}})
  vi.stubGlobal('fetch',fetch)
  vi.stubGlobal('WebSocket',socket)
  try{
    await act(async()=>{await import('./main')})
    const mode=(name:string)=>screen.getByRole('button',{name})
    const switchTo=(name:string)=>{
      const button=mode(name)
      expect(fireEvent.mouseDown(button)).toBe(false)
      fireEvent.click(button)
      expect(button.getAttribute('aria-pressed')).toBe('true')
      expect(host.querySelector('.ordinary-app')?.getAttribute('data-layout')).toBe(name[0])
    }
    expect(mode('A 三栏').getAttribute('aria-pressed')).toBe('true')
    expect(host.querySelector('.ordinary-app')?.getAttribute('data-layout')).toBe('A')
    await act(async()=>{fireEvent.click(screen.getByText('First'))})
    switchTo('B 两栏')
    await act(async()=>{fireEvent.click(screen.getByText('Second'))})
    expect(api.read.mock.calls).toEqual([['1'],['2']])
    switchTo('A 三栏')
    const body=screen.getByLabelText<HTMLTextAreaElement>('正文草稿')
    const title=screen.getByLabelText<HTMLInputElement>('日记标题')
    fireEvent.change(title,{target:{value:'Edited'}})
    body.focus()
    fireEvent.change(body,{target:{value:'draft text'}})
    body.setSelectionRange(1,5)
    for(const name of ['B 两栏','C 专注','A 三栏']){
      switchTo(name)
      expect(screen.getByLabelText('正文草稿')).toBe(body)
      expect(document.activeElement).toBe(body)
      expect([body.value,body.selectionStart,body.selectionEnd]).toEqual(['draft text',1,5])
      expect(title.value).toBe('Edited')
      expect(host.querySelector('.note.selected strong')?.textContent).toBe('Second')
      expect(screen.getByRole('status').textContent).toContain('未保存')
    }
    expect(api.save).not.toHaveBeenCalled()
    const search=screen.getByLabelText<HTMLInputElement>('搜索当前日记列表')
    const noMatch=()=>screen.queryByText('当前列表没有匹配的日记')
    for(const layout of ['A 三栏','B 两栏']){
      switchTo(layout)
      fireEvent.change(search,{target:{value:'missing'}})
      expect(search.value).toBe('missing')
      expect(noMatch()).not.toBeNull()
      expect(host.querySelector('.note')).toBeNull()
      fireEvent.click(mode('清除搜索'))
      expect(document.activeElement).toBe(search)
      expect(search.value).toBe('')
      expect(noMatch()).toBeNull()
      expect(host.querySelector('.note.selected strong')?.textContent).toBe('Second')
      expect(screen.getByLabelText('正文草稿')).toBe(body)
      expect([title.value,body.value]).toEqual(['Edited','draft text'])
    }
    expect(api.save).not.toHaveBeenCalled()
    expect(api.list).toHaveBeenCalledTimes(1)
    expect(api.read.mock.calls).toEqual([['1'],['2']])
    let finish!:()=>void
    api.save.mockImplementation(()=>new Promise(resolve=>{
      finish=()=>resolve({revision:'r2'})
    }))
    await act(async()=>{await vi.advanceTimersByTimeAsync(2000)})
    expect(api.save).toHaveBeenCalledTimes(1)
    expect(api.save).toHaveBeenCalledWith(expect.objectContaining({
      id:'2',title:'Edited',
      document:{type:'doc',attrs:{v:2},content:[
        {type:'paragraph',content:[{type:'text',text:'draft text'}]},
      ]},
    }))
    switchTo('C 专注')
    mode('B 两栏').focus()
    fireEvent.click(mode('B 两栏'))
    expect(mode('B 两栏').getAttribute('aria-pressed')).toBe('true')
    fireEvent.click(screen.getByText('First'))
    expect(screen.getByLabelText('正文草稿')).toBe(body)
    expect(api.read.mock.calls).toEqual([['1'],['2']])
    expect(api.list).toHaveBeenCalledTimes(1)
    expect(api.session).toHaveBeenCalledTimes(1)
    expect(socket).toHaveBeenCalledTimes(1)
    expect(fetch).not.toHaveBeenCalled()
    await act(async()=>{finish()})
    expect(api.save).toHaveBeenCalledTimes(1)
    fireEvent.change(search,{target:{value:'missing'}})
    expect(noMatch()).not.toBeNull()
    let fail!:()=>void
    api.list.mockImplementationOnce(()=>new Promise<never>((_,reject)=>{
      fail=()=>reject(new Error('fixture'))
    }))
    fireEvent.click(mode('刷新日记列表'))
    expect(noMatch()).toBeNull()
    await act(async()=>{fail()})
    expect(noMatch()).toBeNull()
    api.list.mockResolvedValueOnce([])
    await act(async()=>{fireEvent.click(mode('刷新日记列表'))})
    expect(noMatch()).toBeNull()
    expect(search.value).toBe('missing')
  }finally{
    const root=vi.mocked(createRoot).mock.results[0]?.value
    if(root)act(()=>root.unmount())
    host.remove()
    vi.unstubAllGlobals()
    vi.useRealTimers()
  }
})
