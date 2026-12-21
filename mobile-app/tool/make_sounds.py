import numpy as np, wave, subprocess, os, sys
SR=44100; rng=np.random.default_rng(7)
def T(d): return np.arange(int(SR*d))/SR
def env(n,a=.01,r=.1):
    e=np.ones(n); A=int(SR*a); R=int(SR*r)
    if A: e[:A]=np.linspace(0,1,A)
    if R: e[-R:]*=np.linspace(1,0,R)
    return e
def osc(freq, kind='sine'):
    ph=2*np.pi*np.cumsum(freq)/SR
    if kind=='sine': return np.sin(ph)
    if kind=='saw': return 2*((ph/(2*np.pi))%1)-1
    if kind=='square': return np.sign(np.sin(ph))
    if kind=='tri': return 2*np.abs(2*((ph/(2*np.pi))%1)-1)-1
def lp(x,c):  # one-pole lowpass, c in Hz (array or scalar)
    c=np.broadcast_to(np.asarray(c,float),x.shape); a=np.exp(-2*np.pi*c/SR); y=np.zeros_like(x); s=0.
    for i in range(len(x)): s=(1-a[i])*x[i]+a[i]*s; y[i]=s
    return y
def bp(x,f,q=5):  # biquad bandpass (constant)
    w=2*np.pi*f/SR; al=np.sin(w)/(2*q); b0,b2=al,-al; a0,a1,a2=1+al,-2*np.cos(w),1-al
    y=np.zeros_like(x); x1=x2=y1=y2=0.
    for i in range(len(x)):
        v=(b0*x[i]+b2*x2-a1*y1-a2*y2)/a0; x2,x1=x1,x[i]; y2,y1=y1,v; y[i]=v
    return y
def formant(src,fs,gains=None):
    gains=gains or [1]*len(fs); return sum(g*bp(src,f,6) for f,g in zip(fs,gains))
def noise(d): return rng.uniform(-1,1,int(SR*d))
def norm(x,peak=.9): return x/ (np.max(np.abs(x))+1e-9)*peak
def cat(*parts,gap=0):
    out=[]
    for p in parts: out+= [p, np.zeros(int(SR*gap))]
    return np.concatenate(out)
def glide(f0,f1,d,curve=1): t=np.linspace(0,1,int(SR*d))**curve; return f0+(f1-f0)*t
S={}
# roar: low saw with vibrato + growl noise, formant 'aaa', swell
d=2.2; t=T(d); f=glide(95,70,d)*(1+.04*np.sin(2*np.pi*7*t)); src=osc(f,'saw')+.6*lp(noise(d),900)
am=.6+.4*np.abs(np.sin(2*np.pi*23*t)); x=formant(src*am,[500,900,2400],[1,.7,.25]); e=np.minimum(1,t/.35)*np.clip((d-t)/.9,0,1); S['roar']=x*e
d=1.6; t=T(d); f=glide(70,60,d); src=osc(f,'saw')*(0.5+.5*np.abs(np.sin(2*np.pi*30*t)))+.4*lp(noise(d),600); S['growl']=formant(src,[300,700],[1,.5])*env(len(t),.2,.5)
# howl: sine glide up, hold, down, with vibrato + breath
d=2.6; t=T(d); f=np.interp(t,[0,.6,1.8,2.6],[380,640,600,330])*(1+.015*np.sin(2*np.pi*5.5*t)); S['howl']=(osc(f)+.25*osc(2*f)+.05*lp(noise(d),3000))*env(len(t),.3,.6)
# meow: nasal harmonic sweep
d=.8; t=T(d); f=np.interp(t,[0,.25,.8],[480,780,420]); src=osc(f,'saw'); S['meow']=formant(src,np.array([800,1500,2800]).tolist(),[1,.8,.3])*env(len(t),.05,.3)
# bark x2
def bark():
    d=.18; t=T(d); f=glide(520,280,d); s=formant(osc(f,'saw')+.8*noise(d),[700,1400],[1,.6]); return s*np.exp(-t*14)
S['bark']=cat(bark(),bark(),gap=.12)
# quack x3
def quack():
    d=.2; t=T(d); f=glide(330,250,d); s=formant(osc(f,'saw'),[1000,1800,2600],[1,.8,.4])*(.7+.3*np.sign(np.sin(2*np.pi*35*t))); return s*env(len(t),.01,.06)
S['quack']=cat(quack(),quack(),quack(),gap=.08)
# boing: spring
d=.9; t=T(d); f=glide(500,120,d,.5)*(1+.15*np.sin(2*np.pi*14*t)); S['boing']=osc(f)*np.exp(-t*3)
# giggle / laugh: ha-ha pulses with formants
def ha(f0,d=.13):
    t=T(d); s=formant(osc(np.full(len(t),f0)*(1+.05*np.sin(2*np.pi*9*t)),'saw')+.3*noise(d),[750,1200,2600],[1,.6,.3]); return s*env(len(t),.01,.07)
S['giggle']=cat(*[ha(420+i*15) for i in range(6)],gap=.06)
S['laugh']=cat(*[ha(230-i*8,.16) for i in range(7)],gap=.07)
# squeak (penguin): high short glides
def sq(a,b): d=.12; t=T(d); return osc(glide(a,b,d))*env(len(t),.01,.04)
S['squeak']=cat(sq(1400,2000),sq(1500,2200),sq(1300,1900),gap=.07)
# chime: bell arpeggio
def bell(f,d=1.2):
    t=T(d); return sum(a*np.sin(2*np.pi*f*m*t)*np.exp(-t*k) for m,a,k in [(1,1,3),(2.76,.5,5),(5.4,.25,8),(8.9,.12,12)])
notes=[1046,1318,1568,2093]; out=np.zeros(int(SR*1.8))
for i,n in enumerate(notes): s=bell(n); st=int(SR*i*.15); out[st:st+len(s)]+=s[:len(out)-st]
S['chime']=out
S['bell']=cat(bell(2300,.5)[:int(SR*.25)],bell(2300,1.2))
# ribbit
def rib():
    d=.28; t=T(d); return formant(osc(np.full(len(t),140),'saw'),[400,1100],[1,.5])*(np.sin(2*np.pi*28*t)>0)*env(len(t),.01,.08)
S['ribbit']=cat(rib(),rib(),gap=.15)
# baa: nasal vibrato
d=.9; t=T(d); f=330*(1+.06*np.sin(2*np.pi*18*t)); S['baa']=formant(osc(f,'saw'),[600,1700,2700],[1,.7,.3])*env(len(t),.05,.35)
# cluck
def cl(): d=.07; t=T(d); return formant(osc(glide(700,500,d),'saw')+.3*noise(d),[900,2000])*env(len(t),.005,.04)
S['cluck']=cat(cl(),cl(),cl(),cl(),np.zeros(int(SR*.1)),cl(),gap=.09)
# hoot
def hoo(d=.35,f=380): t=T(d); return (osc(glide(f,f*.9,d))+.08*lp(noise(d),1500))*env(len(t),.06,.15)
S['hoot']=cat(hoo(.25),hoo(.5,360),gap=.18)
# gallop: clip-clop
def clop(f): d=.06; t=T(d); return (bp(noise(d),f,4)+.5*np.sin(2*np.pi*f*.5*t))*np.exp(-t*70)
seq=[]; 
for k in range(6): seq+= [clop(900),np.zeros(int(SR*.06)),clop(650),np.zeros(int(SR*.06)),clop(800),np.zeros(int(SR*.16))]
x=np.concatenate(seq); S['gallop']=x*np.linspace(.5,1,len(x))
# whoosh
d=1.0; t=T(d); c=np.interp(t,[0,.5,1],[400,4000,300]); S['whoosh']=lp(noise(d),c)*np.sin(np.pi*t/d)**2*3
S['jet']=(lp(noise(2.2),np.interp(T(2.2),[0,1.1,2.2],[300,2500,250]))*3+.2*osc(glide(900,700,2.2)))*np.sin(np.pi*T(2.2)/2.2)**1.5
# splash
d=1.1; t=T(d); x=lp(noise(d),np.interp(t,[0,.1,1.1],[6000,2500,800]))*np.exp(-t*4)*2
for k in range(8):
    st=int(SR*(.25+.08*k)); bt=T(.05); bb=np.sin(2*np.pi*glide(600+80*k,1400+100*k,.05)*bt)*np.exp(-bt*60)*.3
    x[st:st+len(bb)]+=bb
S['splash']=x
# snap
d=.25; t=T(d); S['snap']=cat(bp(noise(d),1800,2)*np.exp(-t*40),bp(noise(d),1500,2)*np.exp(-t*40),gap=.05)
# screech (eagle)
d=1.3; t=T(d); f=np.interp(t,[0,.2,1.3],[1800,2600,1500])*(1+.03*np.sin(2*np.pi*30*t)); S['screech']=(osc(f,'saw')*.3+.2*bp(noise(d),2500,3))*env(len(t),.03,.5)
# trumpet (elephant)
d=1.4; t=T(d); f=np.interp(t,[0,.3,1.1,1.4],[300,620,560,420])*(1+.03*np.sin(2*np.pi*8*t)); S['trumpet']=formant(osc(f,'saw')+.1*noise(d),[700,1500,3000],[1,.8,.4])*env(len(t),.08,.35)
# engine: revving saw, rising
d=2.4; t=T(d); f=np.interp(t,[0,.5,.9,1.3,2.4],[60,140,110,190,230]); src=osc(f,'saw')+.5*osc(f*2,'square')*.3+.2*noise(d)
S['engine']=lp(src,1800)*(.85+.15*np.sin(2*np.pi*f/2*t))*env(len(t),.05,.4)
# horn: two short beeps two-tone
def beep(d): t=T(d); return lp(osc(np.full(len(t),415),'square')+osc(np.full(len(t),523),'square'),2500)*env(len(t),.01,.03)
S['horn']=cat(beep(.18),beep(.45),gap=.08)
# siren
d=2.6; t=T(d); f=700+250*np.sin(2*np.pi*1.2*t); S['siren']=lp(osc(f,'saw'),3000)*.6*env(len(t),.1,.4)
# choo: whistle chord + chuffs
d=1.2; t=T(d); wh=sum(osc(np.full(len(t),f)) for f in [587,740,880])*env(len(t),.08,.25)
ch=np.concatenate([lp(noise(.12),2000)*np.exp(-T(.12)*25)*1.5 for _ in range(6)]+[np.zeros(1)])
S['choo']=cat(wh,ch,gap=.05)
# heli: chopping
d=2.4; t=T(d); S['heli']=lp(noise(d),500)*3*(np.sin(2*np.pi*12*t)>0.3)*env(len(t),.3,.5)+ .1*osc(np.full(len(t),90),'saw')*env(len(t),.3,.5)
# rocket: rumble rising roar
d=3.0; t=T(d); S['rocket']=lp(noise(d),np.interp(t,[0,1,3],[150,900,2500]))*3*np.minimum(1,t/.8)*np.clip((d-t)/1,0,1)
os.makedirs('out',exist_ok=True)
for k,v in S.items():
    v=norm(v.astype(float),.89); y=(v*32767).astype(np.int16)
    with wave.open(f'out/{k}.wav','wb') as w: w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes(y.tobytes())
    subprocess.run(['ffmpeg','-loglevel','error','-y','-i',f'out/{k}.wav','-c:a','aac','-b:a','64k',f'out/{k}.m4a'],check=True)
print(len(S), sorted(S))
