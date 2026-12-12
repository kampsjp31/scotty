// Filename-based suggestions only; never grants access or auto-publishes.
const tidy=s=>String(s||'').replace(/_/g,' ').replace(/\s+/g,' ').trim();
const catalogTitle=s=>tidy(s).replace(/^\d{1,4}[.)]\s+/,'').replace(/^\d{1,4}\s+-\s+/,'').trim();
const titleKey=s=>catalogTitle(s).toLowerCase().replace(/[’‘]/g,"'").replace(/[–—]/g,'-').replace(/\s+/g,' ');
const instrumentKey=s=>tidy(s).toLowerCase().replace(/[.]/g,'').replace(/\b(?:part|player)\b/g,'').replace(/[- ]+/g,' ').trim();
const aliases=[
 ['Score',/^(?:(?:full|conductor|director|complete|master)\s+)?score(?:\s*\d+)?(?:\s+beam)?$/i],
 ['All',/^(?:all(?:\s+(?:parts|sections|instruments))?|shared score)$/i],
 ['Snare',/^(?:sn(?:are)?\s*(?:dr(?:um)?)?s?|snare drum|snarendrum|sd)$/i],
 ['Tenors',/^(?:tenors?|tenor drums?|quads?|quints?|sextets?)$/i],
 ['Cymbals',/^(?:cym(?:bal)?s?|crash cymbals?)$/i],
 ['Drumset',/^(?:drum\s*(?:set|kit)|drums|kit)$/i],
 ['Electric Bass',/^(?:electric bass(?: guitar)?|bass guitar|e bass)$/i],
 ['Aux Perc',/^(?:aux(?:iliary)?\s*perc(?:ussion)?|accessory percussion)$/i],
 ['Alto Sax',/^(?:alto\s*(?:sax(?:ophone)?)|a sax|asax)$/i],
 ['Tenor Sax',/^(?:tenor\s*(?:sax(?:ophone)?)|t sax|tsax)$/i],
 ['Bari Sax',/^(?:bari(?:tone)?\s*(?:sax(?:ophone)?)|b sax|bsax)$/i],
 ['Soprano Sax',/^(?:soprano\s*sax(?:ophone)?)$/i],
 ['Trumpet',/^(?:trumpet|tpt|trp|trump)$/i],
 ['Cornet',/^(?:cornet|cnt)$/i],
 ['Trombone',/^(?:trombone|tbn|trb|trom)$/i],
 ['Bass Trombone',/^(?:bass trombone|bass tbn)$/i],
 ['Mellophone',/^(?:mellophone|mello|mell)$/i],
 ['Horn',/^(?:french horn|horn(?: in f)?|f horn|hn)$/i],
 ['Baritone',/^(?:baritone(?:\s+(?:bc|tc|bass clef|treble clef))?|bari)$/i],
 ['Euphonium',/^(?:euphonium|euph)(?:\s+(?:bc|tc|bass clef|treble clef))?$/i],
 ['Tuba',/^(?:tuba|sousaphone|sousa)$/i],
 ['Clarinet',/^(?:clarinet|cl|b[♭b] clarinet)$/i],
 ['Bass Clarinet',/^(?:bass clarinet|bass cl|bcl)$/i],
 ['Flute',/^(?:flute|fl)$/i],
 ['Piccolo',/^(?:piccolo|picc)$/i],
 ['Oboe',/^(?:oboe|ob)$/i],
 ['Bassoon',/^(?:bassoon|bsn)$/i],
 ['Percussion',/^(?:percussion|perc)$/i],
 ['Timpani',/^(?:timpani|timp)$/i],
 ['Keyboard',/^(?:keyboard|keys|kbd)$/i],
 ['Guitar',/^(?:guitar|gtr)$/i],
 ['Piano',/^(?:piano|pno)$/i],
 ['Mallets',/^(?:mallets?|mallet percussion)$/i],
 ['Xylophone',/^(?:xylophone|xylo)$/i],
 ['Marimba',/^(?:marimba|mar)$/i],
 ['Vibraphone',/^(?:vibraphone|vibes|vib)$/i],
 ['Glockenspiel',/^(?:glockenspiel|glock|bells)$/i]
];
function detectInstrument(raw){
 const k=instrumentKey(raw);
 if(!k)return null;
 const bd=k.match(/^bass(?: drum| dr)?\s*(\d+)$/);
 if(bd)return {label:'Bass '+Number(bd[1]),bass:true};
 const tn=k.match(/^tenors?\s*([56])\s*drums?$/);
 if(tn)return {label:'Tenors '+tn[1]+' Drums'};
 // Keep clef distinctions and instrument numbers, rather than accidentally merging different parts.
 const n=k.match(/^(.*?)\s*(\d+)$/);
 if(n&&n[1]){
   for(const [label,re] of aliases)if(!['Score','All','Tenors','Snare','Cymbals'].includes(label)&&re.test(n[1].trim())){
     const clef=n[1].match(/\b(bc|tc|bass clef|treble clef)$/i);
     return {label:label+(clef?' '+(/^(bc|bass)/i.test(clef[1])?'BC':'TC'):'')+' '+Number(n[2])};
   }
 }
 for(const [label,re] of aliases)if(re.test(k)){
   const clef=k.match(/\b(bc|tc|bass clef|treble clef)$/i);
   return {label:label+(clef?' '+(/^(bc|bass)/i.test(clef[1])?'BC':'TC'):'')};
 }
 return null;
}
const stripExt=s=>tidy(String(s).replace(/\.pdf$/i,'').replace(/\.(?:musx?|sib|mxl)$/i,''));
function parseName(file,defaultCategory='Repertoire'){
 const path=(file.webkitRelativePath||file.name).split('/');
 const stem=stripExt(file.name);
 const parent=path.length>1?tidy(path[path.length-2]):'';
 const source=path.join(' ');
 const packet=/\bpacket\b|^UIC[_ ]Drumline[_ ]/i.test(file.name);
 const category=packet?'Music Packets':/First[_ ]Principles|warm.?ups|flam[_ ]placements/i.test(source)?'Warm-ups':/fight[_ ]song|pep[_ ]band/i.test(source)?'Pep Band':/Dream.?Team.?Funk|The[_ ]Hitcher|Grand[_ ]Train/i.test(source)?'Long Form':/Pep[_ ]Seven|Flim[_ ]Flam|\bWham\b/i.test(source)?'Short Form':defaultCategory;
 const usefulParent=parent&&!/^(?:parts?|music|scores?|warm.?ups|repertoire|drumline|pep band|pdfs?|downloads?|music packets)$/i.test(catalogTitle(parent));
 let title='', inst=null, note='';
 // Prefer explicit title/part separators, allowing numbered part indexes.
 const separated=stem.match(/^(.+?)\s+[-–—]\s*(?:\d+\s*[-.)]?\s*)?(.+)$/);
 if(separated){inst=detectInstrument(separated[2]);if(inst)title=separated[1];}
 // Files named only for the instrument take the enclosing piece folder name.
 if(!inst){inst=detectInstrument(stem.replace(/^\d+\s*[-.)]?\s+/,''));if(inst&&usefulParent)title=parent;else if(inst)title='';}
 // Match a recognized trailing instrument (longest suffix first).
 if(!inst){
   const words=stem.split(' ');
   for(let i=1;i<words.length;i++){
     const candidate=words.slice(i).join(' ').replace(/^\d+\s*[-.)]?\s+/,'');
     const found=detectInstrument(candidate);
     if(found){inst=found;title=words.slice(0,i).join(' ').replace(/[\s–—-]+$/,'');break;}
   }
 }
 // Score filenames frequently include export-specific boilerplate.
 if(!inst&&/\b(?:score\d*|conductor|director)\b/i.test(stem)){
   inst={label:'Score'};
   title=stem.replace(/\b(?:full|conductor|director|complete|master)?\s*score\d*\b.*$/i,'').replace(/\b(?:eprint|beam)\b/gi,'').replace(/[\s–—-]+\d+$/,'').trim();
 }
 if(packet&&/UIC[_ ]Drumline/i.test(file.name))title='Complete Drumline Packet';
 if(usefulParent&&!packet&&(!title||titleKey(title)===titleKey(parent)||(inst?.label==='Score'&&titleKey(title).startsWith(titleKey(parent)+' '))))title=parent;
 if(!title){title=usefulParent?parent:stem;note='Review title; filename does not identify a piece clearly.';}
 title=catalogTitle(title);
 if(!inst)note+=(note?' ':'')+'Instrument not recognized; assign manually.';
 if(inst?.bass&&!packet){note+=(note?' ':'')+'Source bass number '+inst.label.split(' ')[1]+'; confirm player assignment.';inst=null;}
 if(inst?.label==='Score')note+=(note?' ':'')+'Director score; not shared with students.';
 return {title,instrument:inst?.label||'',category,note};
}
function suggestInstrument(raw,labels){
 if(!raw)return '';
 const canonical=detectInstrument(raw)?.label||raw;
 const exact=labels.filter(x=>x===raw);
 if(exact.length)return raw;
 const matches=[...new Set(labels.filter(x=>(detectInstrument(x)?.label||x).toLowerCase()===canonical.toLowerCase()))];
 return matches.length===1?matches[0]:raw;
}
function groupSuggestions(rows,catalog){
 const existing=new Map();
 for(const p of catalog){const k=JSON.stringify([titleKey(p.title),p.category]);if(!existing.has(k))existing.set(k,new Set());existing.get(k).add(p.title);}
 const groups=new Map();
 for(const q of rows){const k=JSON.stringify([titleKey(q.title),q.category]);if(!groups.has(k))groups.set(k,[]);groups.get(k).push(q);}
 for(const [k,group] of groups){
   const titles=existing.get(k);
   if(titles?.size>1){for(const q of group)q.note+=(q.note?' ':'')+'Multiple existing titles match; choose exact piece title manually.';continue;}
   const preferred=titles?.size===1?[...titles][0]:group.find(q=>q.instrument!=='Score')?.title||group[0].title;
   for(const q of group)if(!q.editedTitle&&q.status!=='Uploaded')q.title=preferred;
 }
 return rows;
}
export {catalogTitle,titleKey,detectInstrument,parseName,suggestInstrument,groupSuggestions};
