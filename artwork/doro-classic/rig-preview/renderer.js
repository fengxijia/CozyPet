window.action='idle';window.setAction=a=>{window.action=a};
window.app=new PIXI.Application({width:720,height:420,backgroundAlpha:0,antialias:true,resolution:1});document.querySelector('#stage').appendChild(app.view);
Promise.all([fetch('model.json').then(r=>r.json()),new Promise((resolve,reject)=>{const t=PIXI.Texture.from('character.png');if(t.baseTexture.valid)resolve(t);else {t.baseTexture.once('loaded',()=>resolve(t));t.baseTexture.once('error',reject)}})]).then(([rig,texture])=>{
 const mesh=new PIXI.SimplePlane(texture,...rig.grid); const vertices=mesh.geometry.getBuffer('aVertexPosition');const rest=new Float32Array(vertices.data);
 const root=new PIXI.Container();root.addChild(mesh);app.stage.addChild(root);mesh.position.set(-rig.width/2,-rig.height/2);root.scale.set(.32);root.position.set(360,210);
 window.rig=rig;window.mesh=mesh;let elapsed=0;
 window.stepRig=(time,action)=>{
  const running=action!=='idle';const v=vertices.data;v.set(rest);
  for(let i=0;i<v.length;i+=2){const x=rest[i],y=rest[i+1];if(y<=rig.constraints.headAboveY||!running)continue;
   let dx=0,dy=0,total=0;
   for(const limb of rig.limbs){const nx=(x-limb.foot[0])/limb.radius[0],ny=(y-limb.foot[1])/limb.radius[1];
    let weight=Math.max(0,1-nx*nx-ny*ny);weight=weight*weight*Math.min(1,Math.max(0,(y-limb.pivot[1])/65));
    const angle=Math.sin(time*7+limb.phase)*rig.constraints.maxLegRotationDegrees*Math.PI/180;
    const px=x-limb.pivot[0],py=y-limb.pivot[1];dx+=(px*Math.cos(angle)-py*Math.sin(angle)-px)*weight;dy+=(px*Math.sin(angle)+py*Math.cos(angle)-py)*weight;total+=weight;
   }
   v[i]+=dx/Math.max(1,total);v[i+1]+=dy/Math.max(1,total);
  }
  vertices.update();root.scale.x=action==='right'?-.32:.32;
  root.x=running?360+(action==='left'?-1:1)*Math.sin(time*.8)*150:360;
  root.y=210+(running?-Math.abs(Math.sin(time*7))*2:0);
 };
 app.ticker.maxFPS=30;app.ticker.add(()=>{elapsed+=app.ticker.deltaMS/1000;stepRig(elapsed,window.action)});window.live2dReady=true;
}).catch(e=>{window.live2dError=String(e);document.querySelector('p').textContent=String(e)});
