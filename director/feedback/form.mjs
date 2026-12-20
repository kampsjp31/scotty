const $=id=>document.getElementById(id);
const form=$('feedback'), photo=$('photo'), send=$('send'), result=$('result');
const version=form.elements.version;
function toggleVersion(){
 const other=version.value==='Other';
 $('custom').hidden=$('build').disabled=!other;
 $('build').required=other;
}
version.onchange=toggleVersion;
toggleVersion();
let image='',generation=0;
async function compress(file){
 if(!['image/jpeg','image/png','image/webp'].includes(file.type)||file.size>10000000)throw Error();
 const img=new Image(),url=URL.createObjectURL(file);
 try{
  img.src=url;
  await img.decode();
  if(img.naturalWidth*img.naturalHeight>32000000)throw Error();
  const canvas=document.createElement('canvas'),ctx=canvas.getContext('2d');
  for(const size of [1920,1440,1080,800,600]){
   const ratio=Math.min(1,size/Math.max(img.naturalWidth,img.naturalHeight));
   canvas.width=Math.max(1,Math.round(img.naturalWidth*ratio));
   canvas.height=Math.max(1,Math.round(img.naturalHeight*ratio));
   ctx.fillStyle='white';ctx.fillRect(0,0,canvas.width,canvas.height);
   ctx.drawImage(img,0,0,canvas.width,canvas.height);
   const data=canvas.toDataURL('image/jpeg',0.82).split(',')[1];
   if(data?.length<=410000)return data;
  }
  throw Error();
 }finally{URL.revokeObjectURL(url);}
}
photo.onchange=async()=>{
 const token=++generation;
 image='';$('attachment').hidden=true;$('preview').removeAttribute('src');result.textContent='';
 const file=photo.files[0];
 if(!file){send.disabled=false;return;}
 send.disabled=true;
 try{
  const data=await compress(file);
  if(token!==generation)return;
  image=data;$('preview').src='data:image/jpeg;base64,'+data;$('attachment').hidden=false;
 }catch{
  if(token===generation){photo.value='';result.textContent='Could not attach this screenshot. Choose a PNG, JPEG or WebP under 10 MB, or send without it.';}
 }finally{if(token===generation)send.disabled=false;}
};
$('remove').onclick=()=>{photo.value='';photo.onchange();};
form.onsubmit=async event=>{
 event.preventDefault();
 if(send.disabled)return;
 const payload=Object.fromEntries(new FormData(form));
 if(!payload.description.trim()){result.textContent='Please describe your feedback.';form.elements.description.focus();return;}
 if(payload.version==='Other')payload.version=$('build').value.trim();
 payload.image=image||null;
 result.textContent='';send.textContent='Sending…';
 const controls=[...form.elements].filter(e=>!e.disabled);
 controls.forEach(e=>e.disabled=true);
 const abort=new AbortController(),timeout=setTimeout(()=>abort.abort(),25000);
 try{
  const response=await fetch('https://juxbjkgyitqimwqswbxj.supabase.co/rest/v1/rpc/send_beta_feedback',{
   method:'POST',headers:{apikey:'sb_publishable_dq1qXfDOnRhhdC7icUGoqw_3eDLd8yt','Content-Type':'application/json'},
   body:JSON.stringify({payload}),signal:abort.signal
  });
  if(!response.ok){
   const error=await response.json().catch(()=>({}));
   result.textContent=error.message==='feedback_busy'?'Too many reports right now. Please try again later.':
    error.message==='image_limit'?'Screenshot storage is full. Remove the screenshot and try again.':'Could not send your report. Check the fields and try again.';
   return;
  }
  form.reset();image='';$('preview').removeAttribute('src');form.hidden=true;
  $('thanks').hidden=false;$('thanks').focus();
 }catch{result.textContent='Delivery could not be confirmed. Check your connection and try again.';}
 finally{clearTimeout(timeout);controls.forEach(e=>e.disabled=false);send.textContent='Send feedback';}
};
send.disabled=false;
