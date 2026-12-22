zzgen ; call the RPMS entry points, then write the HLO message RPMS stored
 s DUZ=206,DUZ(0)="@",DUZ(2)=7819,DUZ("AG")="I",U="^",DT=$$DT^XLFDT,DTIME=300,IOM=80
 d run("newrx-omp-o09","NEWRX^APSPES1(9001)")
 d run("newrx-omp-o09-compound-controlled-pediatric","NEWRX^APSPES1(9002)")
 d run("cancel-omp-o09","CANCEL^APSPES6(9001)")
 q
run(name,call) ;
 n before,ien s before=+$o(^HLB("A"),-1)
 d @call
 s ien=before f  s ien=$o(^HLB(ien)) q:'ien  w name," HLB ",ien,! d dump(ien,"/tmp/zz/"_name_".hl7")
 q
dump(ien,file) ;
 n msg,seg,i,line
 i '$$GETMSG^HLOMSG(ien,.msg) w "no message",! q
 o file:(newversion:stream:nowrap) u file
 w msg("HDR",1),msg("HDR",2),$c(13)
 f  q:'$$HLNEXT^HLOMSG(.msg,.seg)  d
 . s i=0 f  s i=$o(seg(i)) q:'i  w seg(i)
 . w $c(13)
 s $x=0 c file ; $x=0 stops the close appending a line feed
 q
