import test from 'node:test';
import assert from 'node:assert/strict';
import {parseName,detectInstrument,groupSuggestions,suggestInstrument} from './import-parser.mjs';
const parse=(name,path='')=>parseName({name,webkitRelativePath:path});
test('numbered scores and parts share a piece title',()=>{
 const rows=[parse('61. Holiday - Score.pdf'),parse('Holiday - 15 Drumset.pdf'),parse('Holiday - 06 Trumpet 1.pdf')];
 groupSuggestions(rows,[]);
 assert.deepEqual(rows.map(p=>p.title),['Holiday','Holiday','Holiday']);
 assert.deepEqual(rows.map(p=>p.instrument),['Score','Drumset','Trumpet 1']);
});
test('folder score and instrument-only filenames',()=>{
 assert.equal(parse('HOLIDAY GREEN DAY EPRINT 00 - Score Beam.pdf','Music/61. Holiday/HOLIDAY GREEN DAY EPRINT 00 - Score Beam.pdf').title,'Holiday');
 assert.deepEqual([parse('02 Alto Sax 2.pdf','Music/61. Holiday/02 Alto Sax 2.pdf').title,parse('02 Alto Sax 2.pdf','Music/61. Holiday/02 Alto Sax 2.pdf').instrument],['Holiday','Alto Sax 2']);
});
test('aliases, numbered chairs, and clef distinctions',()=>{
 assert.equal(detectInstrument('Snare Drum').label,'Snare');
 assert.equal(detectInstrument('Tpt. 2').label,'Trumpet 2');
 assert.equal(detectInstrument('Drum Set').label,'Drumset');
 assert.equal(detectInstrument('Baritone TC').label,'Baritone TC');
 assert.equal(suggestInstrument('Snare',['Snarendrum']),'Snarendrum');
 assert.equal(parse('Dream Team Funk - Bass 9.pdf').instrument,'');
 assert.equal(parse('Holiday - 04 Bari Sax.pdf').instrument,'Bari Sax');
});
test('existing catalog titles are preserved, ambiguous titles are not guessed',()=>{
 const rows=[parse('Holiday - 01 Alto Sax 1.pdf')];
 groupSuggestions(rows,[{title:'61. Holiday',category:'Repertoire'}]);
 assert.equal(rows[0].title,'61. Holiday');
 const rows2=[parse('Holiday - 01 Alto Sax 1.pdf')];
 groupSuggestions(rows2,[{title:'61. Holiday',category:'Repertoire'},{title:'Holiday',category:'Repertoire'}]);
 assert.match(rows2[0].note,/Multiple existing/);
});
test('no accidental grouping of actual titles with leading numbers',()=>{
 assert.equal(parse('99 Red Balloons - Trumpet 1.pdf').title,'99 Red Balloons');
 assert.equal(parse('7 Nation Army - Drumset.pdf').title,'7 Nation Army');
 assert.equal(parse('Holiday - 02 Unknown Instrument.pdf').instrument,'');
});
