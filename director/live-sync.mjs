// A single writer coalesces rapid absolute-page requests. Rendering is
// independent of the network write; the latest page wins within a command.
export class PageTurnQueue {
  constructor({send, confirmed, desired, valid, accept, failed}) {
    Object.assign(this,{send,confirmed,desired,valid,accept,failed});
    this.running=false;
  }
  async flush() {
    if(this.running)return;
    this.running=true;
    try {
      while(this.valid()&&this.desired()!==this.confirmed()){
        const target=this.desired(),previous=this.confirmed();
        const row=await this.send(target,previous);
        if(!this.valid())return;
        if(!row||row.shared_page!==target)throw Error('Page turn not confirmed. Refresh the score.');
        this.accept(row);
      }
    } catch(error) {if(this.valid())this.failed(error);}
    finally {this.running=false;}
  }
}
export function isNewerState(incoming,current){
 return incoming!=null&&(current==null||Number(incoming.sync_version)>Number(current.sync_version));
}
export function pagesToPrepare(page,count){
 return [page,page+1,page-1,page+2].filter(n=>n>=1&&n<=count);
}
