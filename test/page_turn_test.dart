import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/performance_display.dart';

void main(){
 test('reader edges go forward and backward, middle leaves page unchanged',(){
  for(final width in [360.0,1024.0]){
   expect(pageForTap(page:2,count:3,x:width*.1,width:width),1);
   expect(pageForTap(page:2,count:3,x:width*.9,width:width),3);
   expect(pageForTap(page:2,count:3,x:width*.5,width:width),2);
   expect(pageForTap(page:1,count:3,x:0,width:width),1);
   expect(pageForTap(page:3,count:3,x:width,width:width),3);
  }
 });
}
