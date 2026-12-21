#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
static int head[65536],prev[4194304];
static uint8_t in[4194304],out[5000000];
int main(){
#ifdef _WIN32
  _setmode(0,_O_BINARY);_setmode(1,_O_BINARY);
#endif
  int n=fread(in,1,sizeof in,stdin),o=0,i=0; 
  out[o++]=0x11;out[o++]=n&255;out[o++]=(n>>8)&255;out[o++]=(n>>16)&255;
  for(int k=0;k<65536;k++)head[k]=-1;
  #define H(p) (((in[p]<<8)^(in[p+1]<<4)^in[p+2])&65535)
  while(i<n){int fp=o++,flag=0;
    for(int b=0;b<8&&i<n;b++){int best=0,dist=0,max=n-i<65808?n-i:65808;
      if(max>=3){int c=head[H(i)];for(int t=0;t<64&&c>=0&&i-c<=4096;t++,c=prev[c]){int l=0;while(l<max&&in[c+l]==in[i+l])l++;if(l>best){best=l;dist=i-c;if(l==max)break;}}}
      int step=1;
      if(best>=3){flag|=0x80>>b;step=best;int d=dist-1;
        if(best<=16){out[o++]=((best-1)<<4)|(d>>8);}
        else if(best<=272){int l=best-17;out[o++]=l>>4;out[o++]=((l&15)<<4)|(d>>8);}
        else{int l=best-273;out[o++]=0x10|(l>>12);out[o++]=(l>>4)&255;out[o++]=((l&15)<<4)|(d>>8);}
        out[o++]=d&255;}
      else out[o++]=in[i];
      for(int k=0;k<step;k++,i++) if(i+2<n){prev[i]=head[H(i)];head[H(i)]=i;}
    }
    out[fp]=flag;
  }
  while(o&3)out[o++]=0;
  fwrite(out,1,o,stdout);return 0;}
