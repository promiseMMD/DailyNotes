// @vitest-environment jsdom
import {createRoot} from 'react-dom/client'
import {act,fireEvent,screen,within} from '@testing-library/react'
import {expect,it,vi} from 'vitest'

vi.mock('./rich_canvas',()=>({RichCanvas:()=>null,RichPreview:()=>null}))
vi.mock('react-dom/client',async original=>{
  const client=await original<typeof import('react-dom/client')>()
  return {...client,createRoot:vi.fn(client.createRoot)}
})

it('adds one tag from the workbench without switching documents or retrying',async()=>{
  const host=document.createElement('div')
  host.id='root'
  document.body.append(host)
  const id='aac26e25-4a1d-4b4c-b256-9b0c347d36e2'
  const rows=[
    {id:'a',title:'同名',folderPath:'甲 / 项目',revision:1},
    {id:'b',title:'同名',folderPath:'乙 / 项目',revision:7},
  ]
  const posts:unknown[]=[]
  let delay:Promise<void>|undefined
  let reads=0
  let status=200,changed=true
  const reply=(data:unknown,status=200)=>({ok:status===200,status,json:async()=>data})
  vi.stubGlobal('fetch',async(url:string,options:RequestInit)=>{
    if(url==='/api/session')return reply({authorized:true,csrf:'fixture'})
    if(url==='/api/diaries')return reply({items:[{id,title:'日记样本'}]})
    if(url==='/api/rich/diaries/'+id&&options.method==='GET')
      return reply({id,title:'日记样本',editable:true,revision:'r1',
        document:{type:'doc',attrs:{v:2},content:[{type:'paragraph'}]}})
    if(url==='/api/v3/topics')return reply({schemaVersion:1,topics:[]})
    if(url!=='/api/note-tags')throw Error('unexpected request')
    if(options.method==='GET'){reads++;await delay;return reply(rows)}
    posts.push([options.method,options.headers,JSON.parse(String(options.body))])
    if(!status)throw Error('offline')
    return reply({changed},status)
  })
  let socket:Socket
  class Socket {
    constructor(){socket=this}
    close(){}
    onclose=()=>{}
    onmessage=(_event:{data:string})=>{}
  }
  const signal=(type:string)=>act(()=>{socket.onmessage({data:JSON.stringify({type})})})
  vi.stubGlobal('WebSocket',Socket)
  vi.useFakeTimers({toFake:['setTimeout','clearTimeout']})
  try{
    await act(async()=>{await import('./main')})
    signal('welcome')
    const dialog=host.querySelector('dialog')!
    Object.assign(dialog,{
      showModal(){dialog.open=true},
      close(){dialog.open=false;dialog.dispatchEvent(new Event('close'))},
    })
    const click=async(name:string)=>act(async()=>{
      fireEvent.click(screen.getByRole('button',{name}))
    })
    await click('B 两栏')
    await click('长期记录')
    const month=screen.getByLabelText('选择月份')
    await click('给笔记加标签')
    signal('note-tags-invalidated')
    expect(screen.queryByText('同名 · 甲 / 项目')).toBeNull()
    await click('关闭')
    expect(screen.getByLabelText('选择月份')).toBe(month)
    await click('普通日记')
    await act(async()=>{fireEvent.click(screen.getByText('日记样本'))})
    const draft=screen.getByLabelText<HTMLInputElement>('日记标题')
    fireEvent.change(draft,{target:{value:'未保存草稿'}})
    await click('给笔记加标签')
    const panel=within(dialog)
    const filter=panel.getByLabelText<HTMLInputElement>('筛选笔记')
    const search=(value:string)=>fireEvent.change(filter,{target:{value}})
    const picker=panel.getByLabelText<HTMLSelectElement>('选择笔记')
    const field=panel.getByLabelText<HTMLInputElement>('新增标签')
    const choose=()=>fireEvent.change(panel.getByLabelText('选择笔记'),{target:{value:'b'}})
    const message=()=>panel.getByRole('status').textContent
    expect(panel.getByText('同名 · 甲 / 项目')).toBeTruthy()
    expect(panel.getByText('同名 · 乙 / 项目')).toBeTruthy()
    choose()
    const count=reads
    fireEvent.change(field,{target:{value:' 新 '}})
    search('同名')
    expect(picker.options).toHaveLength(3)
    expect(picker.value).toBe('b')
    search('甲 / 项目')
    expect(picker.options).toHaveLength(2)
    expect(picker.options[1].value).toBe('a')
    expect(picker.value).toBe('')
    expect(panel.getByRole<HTMLButtonElement>('button',{name:'添加标签'}).disabled).toBe(true)
    search('不存在')
    expect(message()).toContain('没有匹配')
    search('乙')
    expect(picker.value).toBe('')
    choose()
    expect(fireEvent.keyDown(filter,{key:'Enter'})).toBe(false)
    expect(reads).toBe(count)
    expect(posts).toHaveLength(0)
    await click('添加标签')
    expect(posts).toEqual([['POST',{'content-type':'application/json','x-moodiary-csrf':'fixture'},
      {id:'b',revision:7,tag:'新'}]])
    expect(message()).toContain('已添加')
    rows[1].revision++
    changed=false
    await click('重新读取')
    choose()
    fireEvent.change(field,{target:{value:'新'}})
    await click('添加标签')
    expect(message()).toBe('标签已存在')
    for(status of [409,0,403,401]){
      await click('重新读取')
      choose()
      fireEvent.change(field,{target:{value:'保留'}})
      await click('添加标签')
      expect(panel.queryByText('同名 · 乙 / 项目')).toBeNull()
      if(status===409||!status){
        expect(field.value).toBe('保留')
        expect(message()).toContain(status?'笔记已变更':'无法确认')
      }else expect(message()).toContain('手机确认配对')
    }
    await click('重新读取')
    choose()
    fireEvent.change(field,{target:{value:'不应写入'}})
    search('乙')
    const cleared=()=>{
      expect(filter.value).toBe('')
      expect(picker.options).toHaveLength(1)
      expect(panel.queryByText('同名 · 甲 / 项目')).toBeNull()
      expect(panel.getByLabelText<HTMLSelectElement>('选择笔记').value).toBe('')
      expect(panel.getByRole<HTMLButtonElement>('button',{name:'添加标签'}).disabled).toBe(true)
    }
    signal('note-tags-invalidated')
    cleared()
    expect(field.value).toBe('')
    let finish!:()=>void
    delay=new Promise<void>(resolve=>{finish=resolve})
    await click('重新读取')
    signal('note-tags-invalidated')
    await act(async()=>{finish()})
    cleared()
    await click('重新读取')
    choose()
    search('同名')
    const before=reads
    act(()=>{socket.onclose()})
    cleared()
    await act(async()=>{await vi.advanceTimersByTimeAsync(400)})
    signal('welcome')
    cleared()
    expect(reads).toBe(before)
    await click('重新读取')
    expect(panel.getByText('同名 · 乙 / 项目')).toBeTruthy()
    expect(posts).toHaveLength(6)
    search('乙')
    await click('关闭')
    expect(filter.value).toBe('')
    expect(picker.options).toHaveLength(1)
    expect(screen.getByLabelText('日记标题')).toBe(draft)
    expect(draft.value).toBe('未保存草稿')
    expect(host.querySelector('.ordinary-app')?.getAttribute('data-layout')).toBe('B')
  }finally{
    const root=vi.mocked(createRoot).mock.results[0]?.value
    if(root)act(()=>root.unmount())
    host.remove()
    vi.useRealTimers()
    vi.unstubAllGlobals()
  }
})
