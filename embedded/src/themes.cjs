'use strict';

const themes = Object.freeze({
  classic: {
    label: '经典浅色', scheme: 'light',
    colors: {surface:'#ffffff', sidebar:'#f7f7f5', hover:'#efefec', selected:'#e9e9e6', border:'#d9d9d4', primary:'#292622', text:'#171717', muted:'#62625e', error:'#a53842', 'on-primary':'#ffffff'}
  },
  coze: {
    label: '扣子紫', scheme: 'light',
    colors: {surface:'#fdfbff',sidebar:'#f3efff',hover:'#e9e1ff',selected:'#ddd0ff',border:'#cbb9ed',primary:'#6344d6',text:'#2a2045',muted:'#5e4b80',error:'#a33250','on-primary':'#ffffff'}
  },
  doubao: {
    label: '豆包简白', scheme: 'light',
    colors: {surface:'#ffffff',sidebar:'#f5f5f5',hover:'#eaeaea',selected:'#dfdfdf',border:'#cdcdcd',primary:'#242424',text:'#181818',muted:'#595959',error:'#a02f39','on-primary':'#ffffff'}
  },
  workbuddy: {
    label: 'WorkBuddy 青绿', scheme: 'light',
    colors: {surface:'#fafffd',sidebar:'#eaf7f2',hover:'#d8eee5',selected:'#c2e6d8',border:'#abd6c7',primary:'#087d64',text:'#153a2f',muted:'#416658',error:'#a02f39','on-primary':'#ffffff'}
  },
  aily: {
    label: 'Aily 蓝', scheme: 'light',
    colors: {surface:'#fbfdff',sidebar:'#eef4ff',hover:'#dee9ff',selected:'#ccddfb',border:'#b3caeb',primary:'#2466c4',text:'#183052',muted:'#496180',error:'#a73043','on-primary':'#ffffff'}
  },
  qwenwork: {
    label: '千问清绿', scheme: 'light',
    colors: {surface:'#fcfffd',sidebar:'#eff8f0',hover:'#dff0e2',selected:'#cee7d4',border:'#b4d4bd',primary:'#277440',text:'#1d3825',muted:'#4d6654',error:'#a02f39','on-primary':'#ffffff'}
  },
  paper: {
    label: '暖纸', scheme: 'light',
    colors: {surface:'#fffcf7', sidebar:'#f4ede1', hover:'#eee4d4', selected:'#e7d8c1', border:'#d7c7b0', primary:'#76542d', text:'#332a20', muted:'#685844', error:'#a02f39', 'on-primary':'#ffffff'}
  },
  forest: {
    label: '松林', scheme: 'light',
    colors: {surface:'#fbfdfb', sidebar:'#edf4ef', hover:'#dfebe3', selected:'#cfe1d6', border:'#bfd3c6', primary:'#24583d', text:'#182e23', muted:'#4d6658', error:'#a13243', 'on-primary':'#ffffff'}
  },
  ocean: {
    label: '海湾', scheme: 'light',
    colors: {surface:'#fbfdff', sidebar:'#edf3fa', hover:'#dfeaf5', selected:'#d0e1f3', border:'#bfd0e3', primary:'#245790', text:'#162c46', muted:'#4c6480', error:'#a73043', 'on-primary':'#ffffff'}
  },
  iris: {
    label: '鸢尾', scheme: 'light',
    colors: {surface:'#fdfbff', sidebar:'#f2edf8', hover:'#e8dff2', selected:'#ded0ed', border:'#ccbddb', primary:'#684489', text:'#30243f', muted:'#655175', error:'#a33250', 'on-primary':'#ffffff'}
  },
  graphite: {
    label: '石墨深色', scheme: 'dark',
    colors: {surface:'#1c1e24', sidebar:'#16181d', hover:'#292d36', selected:'#343b48', border:'#464c59', primary:'#b3c9ff', text:'#eff2f7', muted:'#b0b8c8', error:'#ff9aaa', 'on-primary':'#152541'}
  }
});

function knownTheme(id) { return typeof id === 'string' && Object.hasOwn(themes, id); }

module.exports = { themes, knownTheme };
