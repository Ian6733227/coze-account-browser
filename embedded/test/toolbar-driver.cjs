'use strict';
const {Menu}=require('electron');
exports.open=async(win,label,choose)=>{
  const original=Menu.prototype.popup;let dispatched=false,completed=false,error;
  Menu.prototype.popup=function(){
    try{
      if(!dispatched){const item=this.items.find(x=>x.label===label);if(!item)throw new Error('Toolbar item missing: '+label);dispatched=true;item.click();if(!choose)completed=true;}
      else{choose(this);completed=true;}
    }catch(e){error=e;completed=true;}
  };
  try{
    await win.webContents.executeJavaScript('document.querySelector("#more").click();null');
    for(let n=0;n<300&&!completed;n++)await new Promise(r=>setTimeout(r,25));
    if(error)throw error;if(!completed)throw new Error('Toolbar action timed out: '+label);
  }finally{Menu.prototype.popup=original;}
};
