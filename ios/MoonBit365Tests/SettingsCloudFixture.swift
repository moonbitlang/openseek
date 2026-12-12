import WebKit
import XCTest
@testable import MoonBit365

/// The packaged console runs its own settings components against disposable Cloud records.
enum SettingsCloudFixture {
    @MainActor static func install(in controller: ConsoleController, deviceOnline: Bool = true) throws -> WKWebView {
        let account = WKUserScript(source: """
            localStorage.setItem('seekmoon.account.v1', JSON.stringify({
                token: 'ts_settings_fixture', user: {user_id: '123', login: 'Lin', avatar_url: ''}
            }));
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
        controller.accountWeb.configuration.userContentController.addUserScript(account)
        controller.loadViewIfNeeded()
        let web = try XCTUnwrap(controller.composer.web)
        web.configuration.userContentController.addUserScript(network(deviceOnline: deviceOnline))
        return web
    }

    @MainActor static func removeLegacyScripts(from web: WKWebView) {
        let scripts = web.configuration.userContentController
        let retained = scripts.userScripts.filter {
            !($0.source.contains("window.consoleComposerV1 =") || $0.source.contains("function installConsoleSurfaces("))
        }
        scripts.removeAllUserScripts()
        retained.forEach(scripts.addUserScript)
    }

    static func network(deviceOnline: Bool = true) -> WKUserScript {
        WKUserScript(source: """
        localStorage.setItem('openseek.language', 'en');
        const sessions = ['SwiftUI 设置页', '周会记录', '周会记录'].map((title, i) => ({
            id: '00000000-0000-4000-8000-00000000000' + i, title, updated_at: 1000 - i,
            generating: false, archived: true, approval: 'ask', model: 'deepseek-flash', thinking: 'high'
        }));
        const server = {id:'notes', name:'项目笔记', skill:'notes', source:'notes', auth:'oauth', connected:false, error:null};
        const helper = {...server, id:'files', name:'文件索引', skill:'files', auth:'helper'};
        let pending = false;
        let allowContentImprovement = false;
        let signedIn = true;
        window.WebSocket = class extends EventTarget { close() {} };
        window.fetch = async (input, options = {}) => {
            const request = new Request(input, options);
            const path = new URL(request.url).pathname;
            if (path === '/v2/auth/me') return signedIn ? Response.json({user_id:'123', login:'Lin', avatar_url:''}) : new Response(null, {status:401});
            if (path === '/v2/auth/logout') {
                signedIn = false;
                return new Response(null, {status:204});
            }
            if (path === '/v2/devices') return Response.json({devices:[
                {id:'settings-mac', name:'Office Mac', hostname:'office.local', online:\(deviceOnline)}
            ]});
            if (path === '/v1/me/preferences') {
                if (request.method === 'PATCH') allowContentImprovement = (await request.json()).allow_content_improvement;
                return Response.json({allow_content_improvement:allowContentImprovement});
            }
            if (path === '/v1/sessions') return Response.json({sessions});
            if (path === '/v1/skills/catalog') return Response.json({skills: []});
            if (path === '/v1/me/skills') return Response.json({skills: [{
                id:'typst', name:'typst', description:'Compile Typst documents.', source:'moonbitlang/typst@1.0.0',
                registry:{module_name:'moonbitlang/typst'}, enabled:true, builtin:true
            }]});
            if (path === '/v1/me/skills/typst/content') return Response.json({content:'# Typst documents'});
            if (path.startsWith('/v1/me/connectors/')) {
                const op = path.split('/').pop();
                if (op === 'connect') pending = true;
                if (op === 'cancel') pending = false;
                const authorization = pending ? {url:'https://provider.invalid/activate', attempt:'fixture', code:'SAMPLE-42'} : null;
                return Response.json({connectors:[server, helper], authorization, error:null});
            }
            const index = sessions.findIndex(s => path === '/v1/sessions/' + s.id);
            if (index >= 0 && request.method === 'DELETE') {
                sessions.splice(index, 1);
                return new Response(null, {status:204});
            }
            if (index >= 0 && request.method === 'PATCH') {
                Object.assign(sessions[index], await request.json());
                return new Response(null, {status:204});
            }
            return Response.json({}, {status:404});
        };
        window.open = () => null;
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }
}
