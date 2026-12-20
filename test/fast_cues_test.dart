import 'package:flutter_test/flutter_test.dart';
import 'package:scotty/fast_cues.dart';
import 'package:scotty/hybrid.dart';
import 'package:scotty/offline.dart';

void main(){
 const base=HybridState(ensemble:'e',command:'a',name:'test',active:true,version:10,next:'next',page:1);
 const cue={'base':10,'command':'a'};
 test('only the current queue head can be previewed',(){
  expect(validPreview(base,{...cue,'song':'next'}),isTrue);
  expect(validPreview(base,{...cue,'song':'other'}),isFalse);
  expect(validPreview(base,{...cue,'base':9,'song':'next'}),isFalse);
  expect(validPreview(base,{...cue,'command':'old','song':'next'}),isFalse);
  expect(validPreview(base,{...cue,'page':1,'song':'next'}),isFalse);
  expect(nextIsShared({'next_song_id':'next','upcoming':[{'song_id':'other','shared':true}]}),isFalse);
 });
 test('only synchronized scores follow valid page hints',(){
  const individual=HybridState(ensemble:'e',command:'a',name:'test',active:true,version:10);
  expect(validPreview(individual,{...cue,'page':2}),isFalse);
  expect(validPreview(base,{...cue,'page':2}),isTrue);
  for(final n in [0,65536,2.5,'2',null]){
   expect(validPreview(base,{...cue,'page':n}),isFalse);
  }
 });
 test('offline pack detects a changed storage source',(){
  const current={'id':'one','object_path':'a.pdf'};
  final stored={'id':'one','source_tag':sourceTag(current)};
  expect(matchesSource(stored,current),isTrue);
  expect(matchesSource(stored,{...current,'object_path':'b.pdf'}),isFalse);
  expect(matchesSource(stored,{...current,'id':'two'}),isFalse);
 });
}
