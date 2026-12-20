const statuses=['New','Under review','Planned','In progress','Resolved','Closed'];
const priorities=['Low','Normal','High','Urgent'];
const fields='id,created_at,kind,area,description,device,version,model,contact_name,email,has_image,status,priority,release,notes';
function el(tag,text){
 const node=document.createElement(tag);
 if(text!=null)node.textContent=text;
 return node;
}
function select(values){
 const s=el('select');
 for(const v of values)s.add(new Option(v,v));
 return s;
}
function label(text,input){
 const l=el('label',text);l.append(input);return l;
}
function button(text,click){
 const b=el('button',text);b.type='button';b.onclick=click;return b;
}
export function reviewInbox(db,root){
 let epoch=0,page=0;
 const size=20;
 const filters=el('div'),list=el('div'),notice=el('p'),pager=el('div');
 filters.className=pager.className='feedbackRow';
 notice.setAttribute('role','status');
 const inputs={};
 for(const [key,title,values] of [
  ['status','Status',statuses],['kind','Type',['Bug','Feature request','General feedback']],
  ['device','Device',['Android','iPhone','iPad','Web','Other']],
  ['area','Area',['Music reader','Performance','Library','Connectivity','Account','Other']],
  ['version','Version',null]
 ]){
  const input=inputs[key]=values?select(['All',...values]):el('input');
  if(!values){input.placeholder='Any version';input.maxLength=40;}
  else input.onchange=()=>load(0);
  filters.append(label(title,input));
 }
 inputs.version.onkeydown=e=>{if(e.key==='Enter'){e.preventDefault();load(0);}};
 filters.append(button('Apply / refresh',()=>load(0)));
 root.append(filters,notice,list,pager);
 function render(row,token){
  const card=el('details'),heading=el('summary');
  const title=()=>heading.textContent=[row.status,row.priority,row.kind,row.device,row.version].join(' · ')+' — '+row.description.slice(0,85)+(row.description.length>85?'…':'');
  title();
  const date=new Date(row.created_at).toLocaleString();
  const message=el('p',row.description);message.className='feedbackText';
  card.append(heading,el('small',[date,row.area,row.model].filter(Boolean).join(' · ')),message);
  if(row.contact_name||row.email)card.append(el('p',[row.contact_name,row.email].filter(Boolean).join(' · ')));
  if(row.has_image){
   const show=button('View screenshot',async()=>{
    show.disabled=true;
    try{
     const {data,error}=await db.from('beta_feedback').select('image').eq('id',row.id).single();
     if(token!==epoch)return;
     if(error||!data?.image)throw Error();
     const image=el('img');image.alt='Submitted screenshot';image.src='data:image/jpeg;base64,'+data.image;
     show.replaceWith(image);
    }catch{show.textContent='Retry screenshot';show.disabled=false;}
   });
   card.append(show);
  }
  const group=el('div');group.className='feedbackRow';
  const status=select(statuses),priority=select(priorities),release=el('input'),notes=el('textarea');
  status.value=row.status;priority.value=row.priority;
  release.value=row.release;release.maxLength=40;release.placeholder='e.g. 0.6.4';
  notes.value=row.notes;notes.rows=4;notes.maxLength=8000;
  group.append(label('Status',status),label('Priority',priority),label('Release',release));
  const result=el('span');result.setAttribute('role','status');
  const save=button('Save review',async()=>{
   if(save.disabled)return;
   const patch={status:status.value,priority:priority.value,release:release.value.trim(),notes:notes.value};
   save.disabled=true;result.textContent=' Saving…';
   try{
    const {data,error}=await db.from('beta_feedback').update(patch).eq('id',row.id).select('id').single();
    if(token!==epoch)return;
    if(error||!data)throw Error();
    Object.assign(row,patch);title();result.textContent=' Saved';
   }catch{result.textContent=' Could not save. Check your access and retry.';}
   finally{save.disabled=false;}
  });
  card.append(group,label('Internal notes',notes),save,result);
  list.append(card);
 }
 async function load(index){
  const token=++epoch;
  list.replaceChildren();pager.replaceChildren();notice.textContent='Loading reports…';
  try{
   let q=db.from('beta_feedback').select(fields,{count:'exact'});
   for(const [key,input] of Object.entries(inputs)){
    const value=input.value.trim();
    if(value&&value!=='All')q=q.eq(key,value);
   }
   const {data,error,count}=await q.order('created_at',{ascending:false}).order('id').range(index*size,index*size+size-1);
   if(token!==epoch)return;
   if(error)throw error;
   page=index;
   notice.textContent=count?('Showing '+(1+page*size)+'–'+(page*size+data.length)+' of '+count):'No matching feedback yet.';
   for(const row of data)render(row,token);
   if(page)pager.append(button('Previous',()=>load(page-1)));
   if((page+1)*size<count)pager.append(button('Next',()=>load(page+1)));
  }catch{if(token===epoch)notice.textContent='Could not load feedback. Check administrator access and try again.';}
 }
 root.ontoggle=()=>{if(root.open)load(0);};
 return ()=>{epoch++;root.open=false;list.replaceChildren();notice.textContent='';pager.replaceChildren();};
}
