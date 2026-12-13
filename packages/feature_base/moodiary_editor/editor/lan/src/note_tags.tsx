import {useLayoutEffect,useRef,useState} from 'react'
import {LanApiError,type LanClient,type TagNote} from './api'

export function NoteTags({api,disabled,online,epoch}:{
  api:LanClient,disabled:boolean,online:boolean,epoch:number,
}){
  const dialog=useRef<HTMLDialogElement>(null)
  const pending=useRef(false)
  const [busy,setBusy]=useState(false)
  const [rows,setRows]=useState<TagNote[]>([])
  const [id,setId]=useState('')
  const [tag,setTag]=useState('')
  const [message,setMessage]=useState('')
  const [filter,setFilter]=useState('')
  function matches(row:TagNote,query:string){
    const term=query.trim().toLowerCase()
    return (row.title||'无标题').toLowerCase().includes(term)||
      (row.folderPath||'未分类').toLowerCase().includes(term)
  }
  const visible=rows.filter(row=>matches(row,filter))
  const selected=visible.find(row=>row.id===id)
  const valid=!!tag.trim()&&!/[,，]/.test(tag)

  function clearList(){
    setFilter('')
    setRows([])
    setId('')
  }

  const generation=useRef(0)
  useLayoutEffect(()=>{
    generation.current++
    pending.current=false
    setBusy(false)
    clearList()
    setTag('')
    setMessage('权限或连接已变化，请确认手机授权后重新读取。如曾提交，请在手机核对。')
  },[epoch])

  async function request(note?:TagNote){
    if(pending.current||disabled)return
    if(!online)return
    const ticket=generation.current
    pending.current=true
    setBusy(true)
    setMessage(note?'正在添加…':'正在读取…')
    try{
      if(note){
        const changed=await api.appendTag(note,tag.trim())
        if(ticket!==generation.current)return
        setMessage(changed?'已添加，请重新读取最新版本后继续。':'标签已存在')
        if(changed)clearList()
        setTag('')
      }else{
        clearList()
        const list=await api.tagNotes()
        if(ticket!==generation.current)return
        setRows(list)
        setMessage(list.length?'请选择笔记':'没有可选的未归档笔记')
      }
    }catch(error){
      if(ticket!==generation.current)return
      clearList()
      const status=error instanceof LanApiError?error.status:0
      if(status===401||status===403){
        setTag('')
        setMessage('请在手机确认配对并开启“允许这台电脑给笔记加标签”，再重新读取。')
      }else if(status===409){
        setMessage('笔记已变更或不可用，请重新读取并确认后再添加。')
      }else{
        setMessage(note?'无法确认是否已添加，请在手机核对后重新读取。':'读取失败，请检查连接后重新读取。')
      }
    }finally{
      if(ticket===generation.current){
        pending.current=false
        setBusy(false)
      }
    }
  }

  return <>
    <button disabled={disabled} aria-haspopup="dialog" onClick={()=>{
      dialog.current?.showModal()
      void request()
    }}>给笔记加标签</button>
    <dialog ref={dialog} className="note-tags" aria-label="给笔记加标签"
      onCancel={e=>{if(pending.current)e.preventDefault()}}
      onClose={e=>{if(!e.currentTarget.open){clearList();setTag('');setMessage('')}}}
      onKeyDown={e=>{
        if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='s'){
          e.stopPropagation();e.preventDefault()
        }
      }}>
      <form onSubmit={e=>{
        e.preventDefault()
        if(selected&&valid)void request(selected)
      }}>
        <strong>给笔记加标签</strong>
        <input type="search" aria-label="筛选笔记" placeholder="按标题或文件夹路径筛选"
          autoComplete="off" value={filter} disabled={busy||!rows.length}
          onKeyDown={e=>{if(e.key==='Enter'&&!e.nativeEvent.isComposing)e.preventDefault()}}
          onChange={e=>{
            const next=e.target.value
            setFilter(next)
            if(selected&&!matches(selected,next))setId('')
          }}/>
        <select aria-label="选择笔记" value={id} disabled={busy||!visible.length}
          onChange={e=>{setId(e.target.value);setMessage('')}}>
          <option value="">选择笔记</option>
          {visible.map(row=><option key={row.id} value={row.id}>
            {row.title||'无标题'} · {row.folderPath||'未分类'}
          </option>)}
        </select>
        {selected&&<small>{selected.title||'无标题'} · {selected.folderPath||'未分类'}</small>}
        <input aria-label="新增标签" placeholder="一个标签，不含逗号" autoComplete="off"
          value={tag} disabled={busy||!rows.length} onChange={e=>{setTag(e.target.value);setMessage('')}}/>
        <div role="status">{rows.length>0&&!visible.length?'没有匹配的笔记':online?message:'连接未确认，请连接手机后重新读取。'}</div>
        <div>
          <button type="submit" disabled={!online||busy||!selected||!valid}>添加标签</button>
          <button type="button" disabled={!online||busy} onClick={()=>void request()}>重新读取</button>
          <button type="button" disabled={busy} onClick={()=>dialog.current?.close()}>关闭</button>
        </div>
      </form>
    </dialog>
  </>
}
